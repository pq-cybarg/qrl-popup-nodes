#!/usr/bin/env bash
# install-qrl-root-ca.sh — add (or remove) the QRL popup-node local
# CA root to the OS trust store so Chrome/Brave/Safari/Firefox show
# the green padlock for https://localhost:8080/ (and anywhere else
# our Ed25519 leaves are served from).
#
# The root CA at docker/tls/qrl-local-ca/root.cert is an Ed25519
# self-signed authority with CN="QRL popup-node local CA" and no
# identifying metadata (operator name is NOT baked in, unlike mkcert).
# It signs only localhost + 127.0.0.1 leaves scoped to this host.
#
# Why not ship mkcert?
#   mkcert embeds the OS user's full name in the root CA's OU
#   (`<username>@<host> (<Full Name>)`), which then shows up in
#   every browser's cert viewer. That's an OPSEC leak for any
#   operator who screenshots or shares their dashboard. Our CA is
#   generated via plain openssl with a scrubbed subject.
#
# Usage:
#   scripts/install-qrl-root-ca.sh              # install, auto-detect OS
#   scripts/install-qrl-root-ca.sh --uninstall  # remove from trust store
#   scripts/install-qrl-root-ca.sh --cert path  # install a different cert
#   scripts/install-qrl-root-ca.sh --dry-run    # print the command only
#
# What it does per OS:
#   macOS   — `security add-trusted-cert -d -r trustRoot
#                 -k /Library/Keychains/System.keychain root.cert`
#             (system keychain; needs sudo).
#   Linux   — Debian/Ubuntu:   /usr/local/share/ca-certificates/ +
#                              `update-ca-certificates`
#             Fedora/RHEL:     /etc/pki/ca-trust/source/anchors/ +
#                              `update-ca-trust`
#             Arch:            /etc/ca-certificates/trust-source/anchors/ +
#                              `trust extract-compat`
#             Firefox/NSS stores on Linux are per-profile — those
#             need a separate certutil step; see docs/tls-strategy.md.
#   Windows — `certutil -addstore -f Root root.cert` (admin PowerShell)
#   WSL     — detected as Linux (above). For Windows browsers running
#             under WSL, run the Windows variant from cmd.exe.
#
# Requires sudo on macOS/Linux. Script will prompt once via `sudo -v`
# before touching anything, and run the trust-store write under sudo
# so you don't have to.

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

CERT_PATH="${REPO_ROOT}/docker/tls/qrl-local-ca/root.cert"
MODE=install
DRY_RUN=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --install)   MODE=install;   shift ;;
    --uninstall) MODE=uninstall; shift ;;
    --cert)      CERT_PATH="$2"; shift 2 ;;
    --dry-run)   DRY_RUN=1;      shift ;;
    -h|--help)   sed -n '2,45p' "$0"; exit 0 ;;
    *) echo "unknown flag: $1" >&2; exit 2 ;;
  esac
done

[[ -f "$CERT_PATH" ]] || { echo "cert not found: $CERT_PATH" >&2; exit 1; }

# Derive the cert's subject + fingerprint for the removal path on
# macOS. Apple's `security delete-certificate -Z <hash>` takes ONLY a
# SHA-1 hash — this is a legacy API and no SHA-384/SHA-256 variant is
# exposed (confirmed via `security help delete-certificate` on macOS
# 15.x, and Apple's `SecurityFoundation.framework`). SHA-1 is both
# CNSA-2.0-deprecated and FIPS-deprecated for signing, but here it is
# used ONLY as a locally-computed cert identifier for a lookup in the
# user's own keychain — no attacker gets to supply a colliding cert
# because the keychain already stores the exact bytes. Audited and
# retained as an external-API-forced exception; see
# docs/cnsa-hash-audit.md. Windows `certutil -delstore Root <sha1>`
# below is the same constraint: Windows cert-store lookup takes the
# SHA-1 thumbprint only.
SUBJECT="$(openssl x509 -in "$CERT_PATH" -noout -subject | sed 's/^subject=//')"
SHA1="$(openssl x509 -in "$CERT_PATH" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g' | tr A-Z a-z)"
SHA256="$(openssl x509 -in "$CERT_PATH" -noout -fingerprint -sha256 | sed 's/.*=//; s/://g' | tr A-Z a-z)"
# SHA3-384 fingerprint (CNSA 2.0 approved) — printed alongside SHA-1
# so an operator pinning the cert externally has a CNSA-compliant
# identifier to use even though the OS keychain API only takes SHA-1.
SHA3_384="$(openssl x509 -in "$CERT_PATH" -outform DER | openssl dgst -sha3-384 2>/dev/null | awk '{print $NF}' | tr A-Z a-z)"

echo "cert:        $CERT_PATH"
echo "subject:     $SUBJECT"
echo "SHA-1:       $SHA1       (macOS/Windows keychain lookup; external-API-forced)"
echo "SHA-256:     $SHA256"
echo "SHA3-384:    ${SHA3_384:-unavailable}  (CNSA 2.0 approved; for external pinning)"
echo "mode:        $MODE"
echo

run() {
  echo "$ $*"
  if [[ $DRY_RUN -eq 0 ]]; then "$@"; fi
}

case "$(uname -s)" in
  Darwin)
    STORE="/Library/Keychains/System.keychain"
    if [[ "$MODE" == install ]]; then
      if [[ $DRY_RUN -eq 0 ]]; then
        echo "Need sudo to write to the system keychain. One prompt follows."
        sudo -v
      fi
      run sudo security add-trusted-cert -d -r trustRoot -k "$STORE" "$CERT_PATH"
      [[ $DRY_RUN -eq 0 ]] && { echo; echo "Installed. Open https://localhost:8080/ — Chrome/Brave/Safari should show a green padlock."; echo "Firefox uses its own cert DB; for Firefox trust see docs/tls-strategy.md (certutil step)."; }
    else
      if [[ $DRY_RUN -eq 0 ]]; then
        echo "Need sudo to remove from the system keychain."
        sudo -v
      fi
      run sudo security delete-certificate -Z "$SHA1" "$STORE"
      [[ $DRY_RUN -eq 0 ]] && echo "Removed."
    fi
    ;;

  Linux)
    if [[ -f /etc/debian_version ]] || command -v update-ca-certificates >/dev/null 2>&1; then
      ANCHOR_DIR="/usr/local/share/ca-certificates"
      ANCHOR_NAME="qrl-popup-node-local-ca.crt"
      UPDATE_CMD="update-ca-certificates"
    elif command -v update-ca-trust >/dev/null 2>&1; then
      ANCHOR_DIR="/etc/pki/ca-trust/source/anchors"
      ANCHOR_NAME="qrl-popup-node-local-ca.pem"
      UPDATE_CMD="update-ca-trust extract"
    elif command -v trust >/dev/null 2>&1; then
      ANCHOR_DIR="/etc/ca-certificates/trust-source/anchors"
      ANCHOR_NAME="qrl-popup-node-local-ca.crt"
      UPDATE_CMD="trust extract-compat"
    else
      echo "unknown Linux trust store layout; install cert manually at /etc/ssl/certs/ then run your distro's trust-update tool" >&2
      exit 1
    fi
    [[ $DRY_RUN -eq 0 ]] && sudo -v
    if [[ "$MODE" == install ]]; then
      run sudo cp "$CERT_PATH" "$ANCHOR_DIR/$ANCHOR_NAME"
      run sudo $UPDATE_CMD
      [[ $DRY_RUN -eq 0 ]] && { echo "Installed. Chrome/Brave/Edge/Chromium use the system trust store."; echo "Firefox uses its own NSS DB — see docs/tls-strategy.md for the certutil step per profile."; }
    else
      run sudo rm -f "$ANCHOR_DIR/$ANCHOR_NAME"
      run sudo $UPDATE_CMD
      [[ $DRY_RUN -eq 0 ]] && echo "Removed."
    fi
    ;;

  MINGW*|MSYS*|CYGWIN*)
    # Windows. Need an elevated shell; the user runs this from an
    # admin PowerShell or admin cmd. We can't `sudo` to elevate
    # from a non-admin terminal.
    if [[ "$MODE" == install ]]; then
      run certutil -addstore -f Root "$CERT_PATH"
      echo "Installed. Chrome/Edge/IE use the Windows system store. Firefox is separate."
    else
      run certutil -delstore Root "$SHA1"
      echo "Removed."
    fi
    ;;

  *)
    echo "unsupported OS: $(uname -s)" >&2
    exit 2
    ;;
esac
