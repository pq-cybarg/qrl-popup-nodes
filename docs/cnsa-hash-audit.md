---
title: CNSA 2.0 hash & MAC audit
nav_order: 17
---

# CNSA 2.0 hash & MAC audit

> **Scope**: every hash-function / MAC call reachable from code we
> author in this repo. Last audited: 2026-12-24 for TLS-8.

## CNSA 2.0 approval list (reference)

NSA's CNSA 2.0 (Jan 2026 migration guidance) approves, for new work:

| Family | Approved | Purpose |
|---|---|---|
| Hash | SHA-384, SHA-512 (FIPS 180-4) | general / KDF / signing input |
| Hash | SHA3-384, SHA3-512 (FIPS 202) | general; preferred over SHA-2 for new designs |
| XOF | SHAKE128, SHAKE256 (FIPS 202) | variable-length digests, MGF |
| MAC | HMAC over any CNSA hash | general |
| MAC | KMAC128, KMAC256 (NIST SP 800-185) | preferred new MAC |
| KEM | ML-KEM (FIPS 203), X25519 (hybrid) | key establishment |
| Sig | ML-DSA (FIPS 204), ML-SLH (FIPS 205) | signatures |

**Explicitly deprecated under CNSA 2.0**: SHA-1, SHA-224, SHA-256,
ECDSA/ECDH with any curve smaller than P-384, RSA < 3072-bit,
Ed25519 (transitional only), AES-128 for new work.

## Scorecard

### MOVED to CNSA 2.0 approved algorithms

| Site | Was | Now | Notes |
|---|---|---|---|
| `package-distributions.sh` SHA3-384SUMS | SHA-256 only | SHA3-384 + SHA-384 (both CNSA 2.0) | SHA-256 kept as legacy for pre-RC1 GitHub Actions |
| `docker/sign-images.sh` release signing | ML-DSA-87 over SHA-256(manifest) | **primary**: ML-DSA-87 over SHA3-384(SHA3-384SUMS.txt) | SHA-256 manifest still emitted for pre-RC1 compat |
| `docker/verify-images.sh` release verify | SHA-256 only | prefers SHA3-384, falls back to SHA-256 with warning | |
| `status-server.js` release API | `SHA256SUMS.txt` only | `SHA3-384SUMS.txt` primary, `SHA256SUMS.txt` legacy fallback | returned in `manifests.{primary,legacy}` for UI badges |
| `scripts/install-qrl-root-ca.sh` cert ID print | SHA-1 + SHA-256 only | adds SHA3-384 for external pinning | SHA-1 retained for OS keychain API (see below) |

### KEPT at non-CNSA-2.0 algorithms (external-API-forced)

Each of these is a site where the hash algorithm is fixed by an
external interface we do not control. Changing it would break the
contract. Every one carries an in-file comment pointing at this
audit doc.

| File:line | Algorithm | API constraint |
|---|---|---|
| `scripts/chrome-pq.sh` SPKI pin | **SHA-256** | Chromium's `--ignore-certificate-errors-spki-list` is defined in BoringSSL as `net::HashValueTag::SHA256` and accepts no other digest. Pinning an SPKI for Chrome's bypass requires SHA-256 by API. |
| `scripts/install-qrl-root-ca.sh` macOS `security -Z` | **SHA-1** | Apple's `security delete-certificate -Z <hash>` and `certutil -delstore Root <hash>` on Windows both take only the SHA-1 thumbprint. Used here ONLY as a local identifier against the user's own keychain; no attacker-supplied collisions apply. |
| `qrl-2.0/tools/qrl-mtc-ca/tree.go` MTC Merkle | **SHA-256** | draft-ietf-plants-merkle-tree-certs-07 §4 and RFC 6962 both pin the Merkle hash to SHA-256 on the wire. Changing it breaks interop with Cloudflare's reference flow and Chrome Canary's `--enable-features=MerkleTreeCerts`. The ML-DSA-87 signature over the tree head is itself CNSA 2.0 compliant. Revisit when the draft adds hash agility (expected draft-08+). |

### Not applicable — already compliant

| Site | Algorithm | Why in-scope / why compliant |
|---|---|---|
| `status-server.js:7094` keystore KDF | **SHA-384** | Argon2id KDF output post-processed through SHA-384; CNSA 2.0 approved. |
| `qrl-2.0/upstream/go-qrl` precompile `0x06` | **SHAKE256** | QIP #46 canonical shake256hash precompile; SHAKE256 is CNSA 2.0 approved. |
| `qrl-2.0/upstream/qrysm` validator deposits | **SHA3-256** (keccak) | Ethereum-origin deposit merkle; not on CNSA 2.0 list but preserved for upstream protocol compatibility (this is a chain-protocol constant, not a security boundary we own). |
| X25519MLKEM768 KEX (all TLS tiers) | — | FIPS 203 ML-KEM via X25519 hybrid. CNSA 2.0 aligned per NSA 2026 migration guidance. |
| ML-DSA-87 signatures (all cert tiers + release signing) | — | FIPS 204 Level 5. CNSA 2.0 compliant. |

## Residual sites with SHA-256 (not-yet-moved; low-priority)

These are internal integrity checks where CNSA 2.0 non-compliance is
tolerable but should be revisited:

| File:line | Use | Priority |
|---|---|---|
| upstream `qrysm/` deposit root hashing | protocol constant | upstream — not ours to change |
| `go-zond/go-qrl` keccak block-hash | protocol constant | upstream — not ours to change |
| legacy pre-RC1 release flow fallback | explicit compat | retained with warning in verify-images.sh |

## Verification

Run the audit manually:

```sh
# Primary — SHA3-384 everywhere we own
grep -rnE 'sha256|SHA-256|SHA256|sha-256' \
    status-server.js \
    docker/sign-images.sh docker/verify-images.sh \
    package-distributions.sh \
    scripts/chrome-pq.sh scripts/install-qrl-root-ca.sh \
    scripts/gen-client-cert.sh \
    qrl-2.0/tools/qrl-mtc-ca/tree.go

# Every match should fall into one of these buckets:
#  (a) an external-API-forced site with a comment pointing at this doc
#  (b) a legacy / pre-RC1-compat path with a docstring saying so
#  (c) a hashLabel string literal (not an actual crypto call)
```

## When this doc goes stale

Revisit when any of the following happens:
- draft-ietf-plants-merkle-tree-certs promotes beyond draft-07 with
  hash agility → `qrl-mtc-ca/tree.go` moves to SHAKE256 / SHA3-384.
- Chromium ships SHA3-384 as a supported SPKI pin algorithm in
  `net::HashValueTag` → `chrome-pq.sh` drops the SHA-256 exception.
- Apple adds a `-Z` variant for SHA-256/SHA3-384 keychain lookup →
  `install-qrl-root-ca.sh` drops the SHA-1 exception.
- CNSA 3.0 lands → full re-audit; this doc gets rewritten against
  the new approval list.
