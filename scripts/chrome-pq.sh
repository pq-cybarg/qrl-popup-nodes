#!/usr/bin/env bash
# chrome-pq.sh — launch a Chromium-family browser in a way that
# accepts the popup-node dashboard's PQ-TLS (ML-DSA-87-signed) cert
# on :8443 right now, without waiting for BoringSSL to add
# ML-DSA-87 validation to the mainline TLS trust chain.
#
# How it works:
#   1. Reads the SPKI SHA-256 of the current TLS cert at
#      docker/tls/mldsa-tls.cert.
#   2. Launches Chrome / Brave / Edge with:
#        --ignore-certificate-errors-spki-list=<SPKI>
#      Chromium treats connections that present ANY cert with that
#      SPKI as "trusted enough" for that session. No wildcard
#      bypass — only the one cert. Still shows "Not Secure" in the
#      URL bar but connects and loads content normally.
#   3. Uses a dedicated --user-data-dir so this permissive setting
#      does NOT leak into your normal browsing profile.
#
# Why not just dismiss the self-signed warning?
#   The ML-DSA-87 cert fails earlier than that — BoringSSL doesn't
#   recognize the signature algorithm at all, so Chrome returns
#   ERR_SSL_PROTOCOL_ERROR before the usual "Advanced → Proceed"
#   bypass screen even shows. --ignore-certificate-errors-spki-list
#   is the only mechanism that gets around it.
#
# Why not --ignore-certificate-errors (no list)?
#   That turns off ALL cert validation globally for the session, on
#   every origin. Dangerous. The SPKI list form only bypasses for
#   exactly the cert that matches the pin.
#
# Usage:
#   scripts/chrome-pq.sh                       # Chrome if present, else Brave, else Edge
#   scripts/chrome-pq.sh --brave               # force Brave
#   scripts/chrome-pq.sh --chrome              # force Chrome
#   scripts/chrome-pq.sh --edge                # force Edge
#   scripts/chrome-pq.sh --cert path/to.cert   # pin a different cert
#   scripts/chrome-pq.sh --url https://...     # open a different URL (default :8443 dashboard)
#   scripts/chrome-pq.sh --list-pin            # just print the SPKI pin and exit

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

BROWSER=""
CERT_PATH="${REPO_ROOT}/docker/tls/mldsa-tls.cert"
URL="https://127.0.0.1:8443/"
LIST_PIN=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --chrome)      BROWSER=chrome;     shift ;;
    --brave)       BROWSER=brave;      shift ;;
    --edge)        BROWSER=edge;       shift ;;
    --cert)        CERT_PATH="$2";     shift 2 ;;
    --url)         URL="$2";           shift 2 ;;
    --list-pin)    LIST_PIN=1;         shift ;;
    -h|--help)     sed -n '2,46p' "$0"; exit 0 ;;
    *)             echo "unknown flag: $1" >&2; exit 2 ;;
  esac
done

[[ -f "$CERT_PATH" ]] || { echo "cert not found: $CERT_PATH" >&2; exit 1; }

# SPKI SHA-256, base64-encoded — this is what Chromium matches on.
#
# CNSA 2.0 note: SHA-256 is NOT on the CNSA 2.0 approval list, but the
# algorithm is fixed by Chromium's --ignore-certificate-errors-spki-list
# implementation (BoringSSL `net::HashValueTag::SHA256` — see Chromium
# `net/cert/x509_util.cc`). We cannot substitute SHA-384 or SHA3-384
# here without breaking the external API contract with the browser.
# Audited and retained as an external-API-forced exception; see
# docs/cnsa-hash-audit.md.
SPKI="$(openssl x509 -in "$CERT_PATH" -pubkey -noout \
          | openssl pkey -pubin -outform der 2>/dev/null \
          | openssl dgst -sha256 -binary \
          | base64)"

if [[ $LIST_PIN -eq 1 ]]; then
  printf 'cert:     %s\n' "$CERT_PATH"
  printf 'SPKI pin: %s\n' "$SPKI"
  exit 0
fi

# Browser detection (macOS first, Linux second).
case "$(uname -s)" in
  Darwin)
    CHROME_BIN='/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'
    BRAVE_BIN='/Applications/Brave Browser.app/Contents/MacOS/Brave Browser'
    EDGE_BIN='/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge'
    ;;
  Linux)
    CHROME_BIN="$(command -v google-chrome    || command -v google-chrome-stable || true)"
    BRAVE_BIN="$(command -v brave-browser     || command -v brave                || true)"
    EDGE_BIN="$(command -v microsoft-edge     || command -v microsoft-edge-stable || true)"
    ;;
  *)
    echo "unsupported OS: $(uname -s). Pick a browser manually and pass:" >&2
    echo "  --ignore-certificate-errors-spki-list=$SPKI" >&2
    exit 2
    ;;
esac

pick_browser() {
  local name="$1" bin="$2"
  [[ -n "$bin" && -x "${bin// /\\ }" ]] || [[ -n "$bin" && -x "$bin" ]] || return 1
  BROWSER="$name"
  BROWSER_BIN="$bin"
  return 0
}

BROWSER_BIN=""
case "$BROWSER" in
  chrome) BROWSER_BIN="$CHROME_BIN" ;;
  brave)  BROWSER_BIN="$BRAVE_BIN" ;;
  edge)   BROWSER_BIN="$EDGE_BIN" ;;
  "")
    # Auto-detect: Chrome → Brave → Edge.
    if   [[ -x "$CHROME_BIN" ]]; then BROWSER=chrome; BROWSER_BIN="$CHROME_BIN"
    elif [[ -x "$BRAVE_BIN"  ]]; then BROWSER=brave;  BROWSER_BIN="$BRAVE_BIN"
    elif [[ -x "$EDGE_BIN"   ]]; then BROWSER=edge;   BROWSER_BIN="$EDGE_BIN"
    else
      echo "No Chromium-family browser found. Install Chrome, Brave, or Edge, or pass --cert to point at a different cert, then retry." >&2
      echo "To do it manually with your own browser, pass this flag:" >&2
      echo "  --ignore-certificate-errors-spki-list=$SPKI --user-data-dir=\$HOME/.chrome-qrl-pq" >&2
      exit 1
    fi
    ;;
esac

[[ -x "$BROWSER_BIN" ]] || { echo "browser binary not executable: $BROWSER_BIN" >&2; exit 1; }

PROFILE_DIR="${HOME}/.${BROWSER}-qrl-pq"
mkdir -p "$PROFILE_DIR"

printf 'launching:  %s\n' "$BROWSER"
printf 'profile:    %s\n' "$PROFILE_DIR"
printf 'SPKI pin:   %s\n' "$SPKI"
printf 'URL:        %s\n' "$URL"
echo

exec "$BROWSER_BIN" \
  --ignore-certificate-errors-spki-list="$SPKI" \
  --user-data-dir="$PROFILE_DIR" \
  --no-first-run \
  --no-default-browser-check \
  "$URL"
