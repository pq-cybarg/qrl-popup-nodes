#!/bin/bash
# Verify a signed release manifest under docker/out/.
#
# Two-step verification, matching how a release consumer would check:
#
#   1. Signature verify — ML-DSA-87 signature over the manifest hash
#      via qrl-2.0/tools/mldsa87keygen -verify. Public key comes from
#      the .qrlsig file (self-declared). Operator MUST cross-reference
#      the publicKey against a pinned trusted key (published on the
#      QRL release page / signed elsewhere) — this script prints the
#      pubkey so the operator can eyeball it against their pinned copy.
#
#   2. Hash verify — re-hash every .oci.tar and check against the
#      manifest entries.
#
# Manifest preference order:
#   SHA3-384SUMS.txt  — primary, CNSA 2.0 approved (FIPS 202). Used when
#                       present, which is every post-RC1 release.
#   SHA256SUMS.txt    — legacy, pre-RC1 only. Used only if the primary
#                       manifest is missing. Prints a warning when fallen
#                       back to, since SHA-256 is not CNSA 2.0 approved.
#
# Both must pass for the release to be trustworthy. This script prints
# clearly which step passed/failed.
#
# Usage:
#   ./docker/verify-images.sh              # verifies docker/out/
#   ./docker/verify-images.sh <dir>        # verifies specified dir

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="${1:-$SCRIPT_DIR/out}"
MLDSA_BIN="${QRL_MLDSA_BIN:-$REPO_ROOT/qrl-2.0/tools/mldsa87keygen/mldsa87keygen}"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
die()  { echo -e "${RED}error:${NC} $*" >&2; exit 1; }
info() { echo -e "${CYAN}==>${NC} $*"; }
warn() { echo -e "${YELLOW}!!!${NC} $*"; }
ok()   { echo -e "${GREEN}✓${NC} $*"; }
bad()  { echo -e "${RED}✗${NC} $*"; }

# ---------- pre-flight ----------

PRIMARY_MANIFEST="$OUT_DIR/SHA3-384SUMS.txt"
PRIMARY_SIG="$OUT_DIR/SHA3-384SUMS.txt.qrlsig"
LEGACY_MANIFEST="$OUT_DIR/SHA256SUMS.txt"
LEGACY_SIG="$OUT_DIR/SHA256SUMS.txt.qrlsig"

# Prefer SHA3-384 (CNSA 2.0 approved). Fall back to SHA-256 only if
# the primary manifest is absent — e.g. a pre-RC1 release that has not
# been re-signed.
if [ -f "$PRIMARY_MANIFEST" ] && [ -f "$PRIMARY_SIG" ]; then
    MANIFEST="$PRIMARY_MANIFEST"
    SIG_FILE="$PRIMARY_SIG"
    HASH_ALGO="sha3-384"
    HASH_LABEL="SHA3-384"
    info "verifying against primary manifest (CNSA 2.0, FIPS 202)"
elif [ -f "$LEGACY_MANIFEST" ] && [ -f "$LEGACY_SIG" ]; then
    MANIFEST="$LEGACY_MANIFEST"
    SIG_FILE="$LEGACY_SIG"
    HASH_ALGO="sha256"
    HASH_LABEL="SHA-256"
    warn "primary SHA3-384 manifest missing — falling back to legacy SHA-256"
    warn "SHA-256 is NOT on the CNSA 2.0 approval list; ask the release"
    warn "signer to re-sign with sign-images.sh from RC1+ for the primary manifest."
else
    die "no manifest found; expected $PRIMARY_MANIFEST or $LEGACY_MANIFEST"
fi

command -v openssl >/dev/null 2>&1 || die "openssl required for hash verification"

if [ ! -x "$MLDSA_BIN" ]; then
    info "building mldsa87keygen..."
    (cd "$(dirname "$MLDSA_BIN")" && go build -buildvcs=false -o mldsa87keygen .) \
        || die "mldsa87keygen build failed"
fi

# ---------- step 1: signature ----------

info "step 1: verifying ML-DSA-87 signature over $MANIFEST"

# Extract signer's declared pubkey + signature from the .qrlsig JSON.
read -r ALGO ADDRESS PUBKEY SIGNATURE < <(SIG_FILE="$SIG_FILE" python3 <<'PY'
import json, os
d = json.load(open(os.environ['SIG_FILE']))
assert d.get('algorithm') == 'ML-DSA-87', 'unexpected algorithm: ' + str(d.get('algorithm'))
print(d['algorithm'], d['address'], d['publicKey'], d['signature'])
PY
)

info "  algorithm:  $ALGO (FIPS 204)"
info "  signer address: $ADDRESS"
info "  signer pubkey: ${PUBKEY:0:32}...${PUBKEY: -32}"
warn "  ↑ operator MUST cross-reference this pubkey against a pinned"
warn "    trusted key published by the QRL release team (else you're"
warn "    trusting the .qrlsig file at face value, which defeats the point)"

# Recompute the manifest hash with the chosen algorithm and verify.
MANIFEST_HASH_HEX=$(openssl dgst "-$HASH_ALGO" "$MANIFEST" | awk '{print $NF}')
info "  manifest hash ($HASH_LABEL): $MANIFEST_HASH_HEX"

if "$MLDSA_BIN" -verify -pubkey "$PUBKEY" -message "$MANIFEST_HASH_HEX" -signature "$SIGNATURE" 2>&1; then
    ok "  signature valid — manifest hasn't been tampered with"
else
    bad "  signature INVALID — manifest was tampered with, or wrong pubkey"
    exit 1
fi

# ---------- step 2: hash-inventory ----------

info "step 2: verifying every listed OCI tarball's $HASH_LABEL"

cd "$OUT_DIR"
verify_ok=1
while IFS= read -r line; do
    [ -z "$line" ] && continue
    expected="${line%% *}"
    fname="${line##* }"
    [ -f "$fname" ] || { bad "  missing: $fname"; verify_ok=0; continue; }
    got=$(openssl dgst "-$HASH_ALGO" "$fname" | awk '{print $NF}')
    if [ "$expected" != "$got" ]; then
        bad "  FAIL  $fname  (expected $expected, got $got)"
        verify_ok=0
    fi
done < "$(basename "$MANIFEST")"

if [ $verify_ok -eq 1 ]; then
    ok "  all listed tarballs match their pinned $HASH_LABEL"
else
    bad "  hash mismatch — one or more tarballs are corrupted or replaced"
    exit 1
fi

# ---------- done ----------

echo
ok "release VERIFIED — signature valid + all image hashes match"
echo
info "trusted signer: $ADDRESS"
