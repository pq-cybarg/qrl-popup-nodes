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
SKIP_FIREFOX=0
# Nick to use in Firefox-family NSS databases. Reused for lookup on uninstall.
FIREFOX_NICK="QRL popup-node local CA"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --install)       MODE=install;      shift ;;
    --uninstall)     MODE=uninstall;    shift ;;
    --check)         MODE=check;        shift ;;
    --cert)          CERT_PATH="$2";    shift 2 ;;
    --dry-run)       DRY_RUN=1;         shift ;;
    --skip-firefox)  SKIP_FIREFOX=1;    shift ;;
    -h|--help)       sed -n '2,45p' "$0"; exit 0 ;;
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

# ============================================================
# Firefox-family browsers (Firefox, LibreWolf, Waterfox, Pale Moon,
# Tor Browser) ship their own NSS trust store per profile. The OS
# system keychain is NOT consulted — a cert installed to the system
# store won't make these browsers happy. We enumerate every known
# profile directory on this host and run `certutil -A` against each.
#
# Profile directory locations:
#   macOS   ~/Library/Application Support/<Vendor>/Profiles/
#           ~/Library/Application Support/Firefox/Profiles/
#           ~/Library/Application Support/LibreWolf/Profiles/
#           ~/Library/Application Support/TorBrowser-Data/Browser/
#   Linux   ~/.mozilla/firefox/
#           ~/.librewolf/
#           ~/.waterfox/
#           ~/.tor-browser/Browser/TorBrowser/Data/Browser/
#   Windows %APPDATA%/Mozilla/Firefox/Profiles/
#           %APPDATA%/LibreWolf/Profiles/
#           ... (profiles.ini inside names the active one)
#
# Each profile dir is a NSS sql: database (cert9.db + key4.db).
# `certutil -d sql:<dir> -A -n "<nick>" -t "C,," -i <cert>` adds the
# CA; `-D -n <nick>` removes it; `-L` lists.

# Enumerate Firefox-family profile dirs on this host. Emits
# one path per line on stdout. No output = no Firefox-family found.
firefox_profile_dirs() {
  local candidates=()
  case "$(uname -s)" in
    Darwin)
      candidates+=(
        "$HOME/Library/Application Support/Firefox/Profiles"
        "$HOME/Library/Application Support/LibreWolf/Profiles"
        "$HOME/Library/Application Support/Waterfox/Profiles"
        "$HOME/Library/Application Support/Pale Moon/Profiles"
        "$HOME/Library/Application Support/TorBrowser-Data/Browser"
      )
      ;;
    Linux)
      candidates+=(
        "$HOME/.mozilla/firefox"
        "$HOME/.librewolf"
        "$HOME/.waterfox"
        "$HOME/.moonchild productions/pale moon"
        "$HOME/.tor-browser/Browser/TorBrowser/Data/Browser"
        "$HOME/snap/firefox/common/.mozilla/firefox"
      )
      ;;
    MINGW*|MSYS*|CYGWIN*)
      candidates+=(
        "$APPDATA/Mozilla/Firefox/Profiles"
        "$APPDATA/LibreWolf/Profiles"
        "$APPDATA/Waterfox/Profiles"
        "$APPDATA/Moonchild Productions/Pale Moon/Profiles"
        "$LOCALAPPDATA/Tor Browser/Browser/TorBrowser/Data/Browser"
      )
      ;;
  esac
  for root in "${candidates[@]}"; do
    [[ -d "$root" ]] || continue
    # Each child dir containing cert9.db is a profile.
    while IFS= read -r -d '' p; do
      echo "$p"
    done < <(find "$root" -maxdepth 2 -name "cert9.db" -print0 2>/dev/null | xargs -0 -I{} dirname "{}" | sort -u | tr '\n' '\0')
  done
}

# Install cert into every discovered Firefox-family profile.
firefox_install() {
  [[ $SKIP_FIREFOX -eq 1 ]] && { echo "  Firefox: skipped (--skip-firefox)"; return 0; }
  if ! command -v certutil >/dev/null 2>&1; then
    echo "  Firefox: certutil not found — install with:"
    case "$(uname -s)" in
      Darwin)  echo "    brew install nss" ;;
      Linux)   echo "    sudo apt install libnss3-tools    # Debian/Ubuntu"
               echo "    sudo dnf install nss-tools        # Fedora/RHEL"
               echo "    sudo pacman -S nss                # Arch" ;;
      MINGW*|MSYS*|CYGWIN*) echo "    certutil ships with the Firefox installer on Windows" ;;
    esac
    return 1
  fi
  local count=0
  while IFS= read -r profile; do
    [[ -z "$profile" ]] && continue
    run certutil -d "sql:$profile" -A -n "$FIREFOX_NICK" -t "C,," -i "$CERT_PATH"
    count=$((count + 1))
  done < <(firefox_profile_dirs)
  if [[ $count -eq 0 ]]; then
    echo "  Firefox: no profile dirs found — nothing to install into."
  else
    echo "  Firefox: added CA to $count profile(s) as nick '$FIREFOX_NICK'"
  fi
}

firefox_uninstall() {
  [[ $SKIP_FIREFOX -eq 1 ]] && return 0
  command -v certutil >/dev/null 2>&1 || return 0
  local count=0
  while IFS= read -r profile; do
    [[ -z "$profile" ]] && continue
    # -D is a no-op if the nick isn't present.
    run certutil -d "sql:$profile" -D -n "$FIREFOX_NICK" 2>/dev/null || true
    count=$((count + 1))
  done < <(firefox_profile_dirs)
  [[ $count -gt 0 ]] && echo "  Firefox: removed from $count profile(s)"
}

# Check mode — list every browser on this host + report whether
# this specific CA is trusted in it. No writes.
check_coverage() {
  echo "Browser cert coverage check for: $CERT_PATH"
  echo "Cert SHA-1 fingerprint: $SHA1"
  echo
  echo "=== OS system trust store ==="
  case "$(uname -s)" in
    Darwin)
      if security find-certificate -c "QRL popup-node local CA" /Library/Keychains/System.keychain >/dev/null 2>&1; then
        echo "  ✓ macOS System keychain  →  Chrome, Brave, Edge, Safari, Opera, Vivaldi, Arc"
      else
        echo "  ✗ macOS System keychain  →  not trusted. Run: scripts/install-qrl-root-ca.sh"
      fi
      ;;
    Linux)
      if grep -qlr "$SHA256" /etc/ssl/certs /usr/local/share/ca-certificates 2>/dev/null; then
        echo "  ✓ Linux system trust store  →  Chrome, Brave, Edge, Chromium, Opera"
      else
        echo "  ✗ Linux system trust store  →  not trusted. Run: scripts/install-qrl-root-ca.sh"
      fi
      ;;
    MINGW*|MSYS*|CYGWIN*)
      if certutil -store Root 2>&1 | grep -qi "QRL popup-node"; then
        echo "  ✓ Windows Root store  →  Chrome, Edge, IE, Opera, Brave"
      else
        echo "  ✗ Windows Root store  →  not trusted. Run from admin shell: scripts/install-qrl-root-ca.sh"
      fi
      ;;
  esac
  echo
  echo "=== Firefox-family (per-profile NSS DB) ==="
  local any=0
  while IFS= read -r profile; do
    [[ -z "$profile" ]] && continue
    any=1
    short="${profile#$HOME/}"
    if command -v certutil >/dev/null 2>&1 && certutil -d "sql:$profile" -L 2>/dev/null | grep -q "^$FIREFOX_NICK"; then
      echo "  ✓ $short"
    else
      echo "  ✗ $short"
    fi
  done < <(firefox_profile_dirs)
  [[ $any -eq 0 ]] && echo "  (no Firefox-family profiles found on this host)"
  echo
  echo "=== Full-PQ tier (:8443 ML-DSA-87 cert) ==="
  echo "  Chromium family: use scripts/chrome-pq.sh (SPKI pin)"
  echo "  Firefox-family:  no support yet — BoringSSL + NSS both lack ML-DSA-87 validation"
  echo "                   until theQRL ships draft-ietf-tls-mldsa through NSS."
}

# --check: pure read, no sudo, no writes. Lists which installed
# browsers would trust this cert. Short-circuits before OS-specific
# install/uninstall logic.
if [[ "$MODE" == check ]]; then
  check_coverage
  exit 0
fi

case "$(uname -s)" in
  Darwin)
    STORE="/Library/Keychains/System.keychain"
    if [[ "$MODE" == install ]]; then
      if [[ $DRY_RUN -eq 0 ]]; then
        echo "Need sudo to write to the system keychain. One prompt follows."
        sudo -v
      fi
      run sudo security add-trusted-cert -d -r trustRoot -k "$STORE" "$CERT_PATH"
      [[ $DRY_RUN -eq 0 ]] && echo "  macOS keychain → Chrome, Brave, Edge, Safari, Opera, Vivaldi, Arc"
      firefox_install
      [[ $DRY_RUN -eq 0 ]] && { echo; echo "Open https://localhost:8080/ — green padlock expected in every installed browser."; }
    else
      if [[ $DRY_RUN -eq 0 ]]; then
        echo "Need sudo to remove from the system keychain."
        sudo -v
      fi
      run sudo security delete-certificate -Z "$SHA1" "$STORE"
      firefox_uninstall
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
      [[ $DRY_RUN -eq 0 ]] && echo "  Linux system store → Chrome, Brave, Edge, Chromium, Opera"
      firefox_install
    else
      run sudo rm -f "$ANCHOR_DIR/$ANCHOR_NAME"
      run sudo $UPDATE_CMD
      firefox_uninstall
      [[ $DRY_RUN -eq 0 ]] && echo "Removed."
    fi
    ;;

  MINGW*|MSYS*|CYGWIN*)
    # Windows. Need an elevated shell; the user runs this from an
    # admin PowerShell or admin cmd. We can't `sudo` to elevate
    # from a non-admin terminal.
    if [[ "$MODE" == install ]]; then
      run certutil -addstore -f Root "$CERT_PATH"
      echo "  Windows Root store → Chrome, Edge, IE, Opera, Brave"
      firefox_install
    else
      run certutil -delstore Root "$SHA1"
      firefox_uninstall
      echo "Removed."
    fi
    ;;

  *)
    echo "unsupported OS: $(uname -s)" >&2
    exit 2
    ;;
esac
