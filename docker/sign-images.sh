#!/bin/bash
# Sign every OCI tarball under docker/out/ with ML-DSA-87 (FIPS 204).
#
# PQ-safe release integrity — no ECDSA/Ed25519/RSA anywhere. Uses the
# same qrl-2.0/tools/mldsa87keygen the wallet stack uses, so the
# signature format is identical to what an on-chain address would sign.
#
# The signing target is a manifest. Two manifests are emitted:
#
#   SHA3-384SUMS.txt        — primary, CNSA 2.0 approved (FIPS 202).
#                             New RC1+ consumers verify against this.
#   SHA256SUMS.txt          — legacy, retained only for pre-RC1
#                             consumers whose toolchain predates the
#                             CNSA 2.0 cutover. SHA-256 is NOT on the
#                             CNSA 2.0 approval list.
#
# Both manifests are signed independently by the same ML-DSA-87 key in
# a single run, so a new consumer can verify the primary manifest end-
# to-end without ever touching the legacy SHA-256 bytes.
#
# Cosign / Sigstore parity is a phase-3 tail (task #79 follow-up); when
# they ship ML-DSA-87 support we can layer on top.
#
# Usage:
#   ./docker/sign-images.sh                          # sign with wallet from qrl-wallet-cli
#   SEED_HEX=<96hex> ./docker/sign-images.sh         # sign directly with a raw seed
#                                                    (dev/test only)
#
# Prerequisites:
#   * OCI tarballs under docker/out/ (produced by build-images.sh)
#   * qrl-2.0/tools/mldsa87keygen/mldsa87keygen binary — auto-built if
#     missing
#
# Output (all under docker/out/):
#   SHA3-384SUMS.txt              — primary manifest (CNSA 2.0)
#   SHA3-384SUMS.txt.qrlsig       — ML-DSA-87 signature over primary
#   SHA256SUMS.txt                — legacy manifest (pre-RC1)
#   SHA256SUMS.txt.qrlsig         — legacy signature
#   verify-images.sh companion    — reads both, prefers primary

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="${OUT_DIR:-$SCRIPT_DIR/out}"
MLDSA_BIN="${QRL_MLDSA_BIN:-$REPO_ROOT/qrl-2.0/tools/mldsa87keygen/mldsa87keygen}"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
die()  { echo -e "${RED}error:${NC} $*" >&2; exit 1; }
info() { echo -e "${CYAN}==>${NC} $*"; }
warn() { echo -e "${YELLOW}!!!${NC} $*"; }
ok()   { echo -e "${GREEN}✓${NC} $*"; }

# ---------- pre-flight ----------

[ -d "$OUT_DIR" ] || die "no OCI tarballs at $OUT_DIR — run ./docker/build-images.sh first"

TARS=("$OUT_DIR"/*.oci.tar)
[ -e "${TARS[0]}" ] || die "no *.oci.tar files under $OUT_DIR"

if [ ! -x "$MLDSA_BIN" ]; then
    info "building mldsa87keygen..."
    (cd "$(dirname "$MLDSA_BIN")" && go build -buildvcs=false -o mldsa87keygen .) \
        || die "mldsa87keygen build failed"
fi

# ---------- manifest generators ----------

# Hash a single file with a given OpenSSL dgst algorithm. OpenSSL
# supports -sha3-384 natively since 1.1.1; we gate on `openssl list
# -digest-algorithms` once up front.
command -v openssl >/dev/null 2>&1 || die "openssl required for SHA3-384 manifest"
openssl list -digest-algorithms 2>/dev/null | grep -qi 'SHA3-384' \
    || die "this openssl build lacks SHA3-384 (need openssl >=1.1.1)"

hash_with() {
    local algo="$1" file="$2"
    # OpenSSL output: SHA3-384(<name>)= <hash>  OR  SHA256(<name>)= <hash>
    openssl dgst "-$algo" "$file" | awk '{print $NF}'
}

write_manifest() {
    local algo="$1" out="$2"
    : > "$out"
    for tar in "${TARS[@]}"; do
        local name hash
        name="$(basename "$tar")"
        hash="$(hash_with "$algo" "$tar")"
        printf '%s  %s\n' "$hash" "$name" >> "$out"
    done
}

sign_manifest() {
    # $1 = algo (e.g. sha3-384 / sha256)
    # $2 = manifest path
    # $3 = sig output path
    # $4 = signed_over description
    local algo="$1" manifest="$2" sig="$3" over="$4"
    local mhash
    mhash="$(hash_with "$algo" "$manifest")"
    info "  manifest hash ($algo): $mhash"

    local sig_json=""
    if [ -n "${SEED_HEX:-}" ]; then
        sig_json=$("$MLDSA_BIN" -sign -seed "$SEED_HEX" -message "$mhash") \
            || die "mldsa87keygen -sign failed ($algo)"
    elif [ -n "${QRL_WALLET_ID:-}" ]; then
        local cli="$REPO_ROOT/bin/qrl-wallet-cli.js"
        [ -x "$cli" ] || die "qrl-wallet-cli.js not found at $cli"
        sig_json=$("$cli" sign --walletId "$QRL_WALLET_ID" --message "$mhash") \
            || die "qrl-wallet-cli sign failed ($algo)"
    else
        die "provide QRL_WALLET_ID=<wallet-id> (via qrl-wallet-cli) or SEED_HEX=<96hex>"
    fi

    SIG_JSON_INPUT="$sig_json" OVER="$over" MHASH="$mhash" python3 <<'PY' > "$sig"
import json, os
sig = json.loads(os.environ['SIG_JSON_INPUT'])
out = {
    'algorithm': 'ML-DSA-87',
    'spec': 'FIPS 204',
    'signed_over': os.environ['OVER'],
    'manifest_hash_hex': os.environ['MHASH'],
    'address': sig['address'],
    'publicKey': sig['publicKey'],
    'signature': sig['signature'],
}
print(json.dumps(out, indent=2))
PY
}

# Primary — SHA3-384 (CNSA 2.0 approved, FIPS 202).
PRIMARY_MANIFEST="$OUT_DIR/SHA3-384SUMS.txt"
PRIMARY_SIG="$OUT_DIR/SHA3-384SUMS.txt.qrlsig"
info "generating $PRIMARY_MANIFEST (CNSA 2.0 primary)"
write_manifest sha3-384 "$PRIMARY_MANIFEST"
while IFS= read -r line; do echo "  $line"; done < "$PRIMARY_MANIFEST"
ok "primary manifest written: $(wc -l < "$PRIMARY_MANIFEST" | tr -d ' ') entries"

# Legacy — SHA-256 (pre-RC1 compat). NOT CNSA 2.0 approved; retained
# only so pre-RC1 verifier tooling doesn't break on a hard cutover.
LEGACY_MANIFEST="$OUT_DIR/SHA256SUMS.txt"
LEGACY_SIG="$OUT_DIR/SHA256SUMS.txt.qrlsig"
info "generating $LEGACY_MANIFEST (pre-RC1 legacy; not CNSA 2.0)"
write_manifest sha256 "$LEGACY_MANIFEST"
ok "legacy manifest written: $(wc -l < "$LEGACY_MANIFEST" | tr -d ' ') entries"

# ---------- sign both ----------

info "signing $PRIMARY_MANIFEST"
sign_manifest sha3-384 "$PRIMARY_MANIFEST" "$PRIMARY_SIG" "SHA3-384(SHA3-384SUMS.txt)"
ok "primary signature: $PRIMARY_SIG"

info "signing $LEGACY_MANIFEST"
sign_manifest sha256 "$LEGACY_MANIFEST" "$LEGACY_SIG" "SHA-256(SHA256SUMS.txt)"
ok "legacy signature:  $LEGACY_SIG"

# Alias for downstream scripts that still expect the SIG_FILE name.
SIG_FILE="$PRIMARY_SIG"
MANIFEST="$PRIMARY_MANIFEST"

# ---------- next steps ----------

echo
info "verify with:"
echo "    ./docker/verify-images.sh"
echo "  or:"
echo "    ./docker/verify-images.sh $OUT_DIR"
