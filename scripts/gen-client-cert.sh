#!/usr/bin/env bash
# gen-client-cert.sh — issue an operator client certificate signed
# by the QRL popup-node local CA, for mTLS authentication against
# the dashboard's mutating API surface.
#
# When the dashboard is started with QRL_TLS_CLIENT_CA pointing at
# docker/tls/qrl-local-ca/root.cert, requests to mutating routes
# (`/api/wallet/*`, `/api/release/*`, `/api/compose/reset`, etc.)
# require a client cert signed by that CA. This script produces one.
#
# The subject's CN names the operator; only the local CA can issue,
# and the server will log that CN whenever it authorizes a mutating
# request — gives you a per-operator audit trail without any
# password shared between operators.
#
# Default signature:
#   Ed25519 — works today, no browser-side algorithm gap.
# Future-ready signatures:
#   --mldsa87 — ML-DSA-87 client cert (full PQ mutual auth; openssl
#               3.5+ clients can present it; browsers today can't
#               select ML-DSA-87 client certs from their key store).
#
# Usage:
#   scripts/gen-client-cert.sh operator-alice
#   scripts/gen-client-cert.sh --mldsa87 operator-alice
#   scripts/gen-client-cert.sh --days 90 operator-alice
#   scripts/gen-client-cert.sh --out ./ops-certs/ operator-alice
#   scripts/gen-client-cert.sh --list   # list issued client certs
#
# Output (under $OUT_DIR, default docker/tls/clients/<cn>/):
#   <cn>.cert   — the leaf cert, chained to the QRL local CA
#   <cn>.key    — private key (chmod 0600)
#   <cn>.p12    — bundle for OS cert stores / browsers (PKCS#12)
#
# Browser setup:
#   1. Install the .p12 into your OS keychain (macOS: double-click in
#      Finder, Keychain Access imports it. Windows: double-click, the
#      Certificate Import Wizard handles it. Linux: `certutil` into
#      the NSS DB per profile).
#   2. Set the cert's trust to "Always Trust" for SSL on macOS, or
#      mark as "trusted for identifying websites" on Firefox.
#   3. Navigate to https://localhost:8080/ — the browser prompts to
#      choose a client cert; pick your operator cert.
#
# openssl / curl setup:
#   curl --cert <cn>.cert --key <cn>.key https://localhost:8080/api/...

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

CA_DIR="${REPO_ROOT}/docker/tls/qrl-local-ca"
CA_CERT="${CA_DIR}/root.cert"
CA_KEY="${CA_DIR}/root.key"
OUT_DIR="${REPO_ROOT}/docker/tls/clients"
DAYS=365
ALGO=ed25519
MODE=issue
CN=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mldsa87|--ml-dsa-87) ALGO=mldsa87; shift ;;
    --ed25519)             ALGO=ed25519; shift ;;
    --days)                DAYS="$2";    shift 2 ;;
    --out)                 OUT_DIR="$2"; shift 2 ;;
    --list)                MODE=list;    shift ;;
    -h|--help)             sed -n '2,55p' "$0"; exit 0 ;;
    *)
      if [[ -z "$CN" && ! "$1" =~ ^-- ]]; then CN="$1"; shift
      else echo "unknown flag: $1" >&2; exit 2
      fi
      ;;
  esac
done

if [[ "$MODE" == list ]]; then
  if [[ -d "$OUT_DIR" ]]; then
    echo "Issued client certs under $OUT_DIR:"
    for d in "$OUT_DIR"/*/; do
      [[ -d "$d" ]] || continue
      local_cn="$(basename "$d")"
      cert="$d/$local_cn.cert"
      if [[ -f "$cert" ]]; then
        exp="$(openssl x509 -in "$cert" -noout -enddate | sed 's/^notAfter=//')"
        algo="$(openssl x509 -in "$cert" -noout -text | grep -m1 'Public Key Algorithm' | sed 's/.*: //')"
        printf '  %-30s  %s  expires: %s\n' "$local_cn" "$algo" "$exp"
      fi
    done
  else
    echo "no client certs issued yet (nothing at $OUT_DIR)"
  fi
  exit 0
fi

[[ -n "$CN" ]] || { echo "need a CN (e.g. 'operator-alice'). See --help." >&2; exit 2; }
[[ -f "$CA_CERT" && -f "$CA_KEY" ]] || {
  echo "QRL local CA missing at $CA_DIR — run scripts/install-qrl-root-ca.sh? Or regen via gen-tls-cert.sh." >&2; exit 1;
}

LEAF_DIR="$OUT_DIR/$CN"
mkdir -p "$LEAF_DIR"

echo "issuing client cert"
echo "  CN:       $CN"
echo "  algo:     $ALGO"
echo "  validity: ${DAYS} days"
echo "  output:   $LEAF_DIR/"
echo "  CA:       $CA_CERT"
echo

# 1. Generate the client private key.
case "$ALGO" in
  ed25519)  openssl genpkey -algorithm Ed25519   -out "$LEAF_DIR/$CN.key" 2>&1 | tail -3 ;;
  mldsa87)  openssl genpkey -algorithm ML-DSA-87 -out "$LEAF_DIR/$CN.key" 2>&1 | tail -3 ;;
esac

# 2. CSR with a minimal subject (just CN; no OU/O leaks).
CSR="$(mktemp)"
trap 'rm -f "$CSR"' EXIT
openssl req -new -key "$LEAF_DIR/$CN.key" -out "$CSR" -subj "/CN=$CN" 2>&1 | head -3

# 3. Extensions file — clientAuth EKU (NOT serverAuth). Required for
#    browsers to offer this cert in the client-cert picker.
EXT="$(mktemp)"
cat > "$EXT" <<EOF
basicConstraints    = critical, CA:FALSE
keyUsage            = critical, digitalSignature
extendedKeyUsage    = clientAuth
subjectKeyIdentifier = hash
EOF

# 4. Sign the CSR with the QRL local CA.
openssl x509 -req -in "$CSR" \
  -CA "$CA_CERT" -CAkey "$CA_KEY" -CAcreateserial \
  -out "$LEAF_DIR/$CN.cert" \
  -days "$DAYS" \
  -extfile "$EXT" 2>&1 | head -3

rm -f "$EXT"

chmod 600 "$LEAF_DIR/$CN.key"
chmod 644 "$LEAF_DIR/$CN.cert"

# 5. PKCS#12 bundle for OS cert stores / browser imports. No passphrase
#    (operator can `openssl pkcs12 -in ... -passout pass:xxx` to add one).
openssl pkcs12 -export \
  -inkey "$LEAF_DIR/$CN.key" \
  -in "$LEAF_DIR/$CN.cert" \
  -certfile "$CA_CERT" \
  -name "QRL operator: $CN" \
  -out "$LEAF_DIR/$CN.p12" \
  -passout pass: 2>&1 | head -3

chmod 600 "$LEAF_DIR/$CN.p12"

echo
echo "Issued successfully:"
ls -la "$LEAF_DIR"/
echo
echo "Verify chain:"
openssl verify -CAfile "$CA_CERT" "$LEAF_DIR/$CN.cert"
echo
echo "Try it against the dashboard (once QRL_TLS_CLIENT_CA is set server-side):"
echo "  curl --cert '$LEAF_DIR/$CN.cert' --key '$LEAF_DIR/$CN.key' -k https://127.0.0.1:8080/api/compose/status"
echo
echo "Install in macOS Keychain (will prompt for your login password):"
echo "  security import '$LEAF_DIR/$CN.p12' -k ~/Library/Keychains/login.keychain"
