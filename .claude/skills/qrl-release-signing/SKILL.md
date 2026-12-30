---
name: qrl-release-signing
description: Build + sign + verify docker-image releases with ML-DSA-87 (FIPS 204 Level 5). Produces two signed manifests — SHA3-384SUMS.txt (primary, CNSA 2.0 approved) and SHA256SUMS.txt (legacy for pre-RC1 consumers). Each manifest independently signed by the same ML-DSA-87 key.
when_to_use: Producing a tagged release of popup-node images. Verifying a received release before `docker load`. Auditing CNSA 2.0 hash compliance. Checking release authenticity against a pinned public key.
side_effects: write — build-images.sh writes `.oci.tar` to docker/out/. sign-images.sh writes SHA3-384SUMS.txt + SHA3-384SUMS.txt.qrlsig + SHA256SUMS.txt + SHA256SUMS.txt.qrlsig. verify-images.sh is read-only.
inputs:
  - SEED_HEX (env) — 96 hex chars for dev signing. Alternative — QRL_WALLET_ID for wallet-cli signing.
  - OUT_DIR (env, optional) — default docker/out/
---

# qrl-release-signing

## Build

```sh
./docker/build-images.sh                 # all 4 images → docker/out/*.oci.tar
./docker/build-images.sh dashboard       # single image
```

## Sign

```sh
SEED_HEX=$(python3 -c "import secrets; print(secrets.token_hex(48))") \
  ./docker/sign-images.sh

# outputs:
#   docker/out/SHA3-384SUMS.txt          primary manifest (CNSA 2.0, FIPS 202)
#   docker/out/SHA3-384SUMS.txt.qrlsig   ML-DSA-87 signature over SHA3-384(SHA3-384SUMS.txt)
#   docker/out/SHA256SUMS.txt            legacy manifest (pre-RC1 compat)
#   docker/out/SHA256SUMS.txt.qrlsig     legacy signature
```

## Verify

```sh
./docker/verify-images.sh
# prefers SHA3-384 manifest, falls back to SHA-256 with a warning if primary missing.
# Two-step check:
#   1. ML-DSA-87 signature valid against the signer's declared pubkey
#   2. Every listed tarball's hash matches
# Operator MUST cross-reference the printed signer pubkey against a pinned trusted key
# (published elsewhere) — else you're trusting the .qrlsig file at face value.
```

## CNSA 2.0 compliance

| Hash | Use | CNSA 2.0 |
|---|---|---|
| SHA3-384 | primary release manifest | ✓ approved (FIPS 202) |
| SHA-384 | optional sidecar for toolchains without SHA3 | ✓ approved (FIPS 180-4) |
| SHA-256 | legacy pre-RC1 compat only | ✗ NOT on approval list |

External-API-forced SHA-256 / SHA-1 sites (Chrome SPKI pin, macOS keychain lookup) are annotated in-source and tracked in `docs/cnsa-hash-audit.md`.

## Verify (end-to-end)

```sh
SEED_HEX=$(python3 -c "import secrets; print(secrets.token_hex(48))") bash docker/sign-images.sh
bash docker/verify-images.sh
# expect: "signature valid", "all listed tarballs match their pinned SHA3-384", "release VERIFIED"
```
