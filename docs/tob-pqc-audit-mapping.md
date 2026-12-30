---
title: Trail of Bits PQC library audits — mapping to our code
nav_order: 18
---

# Trail of Bits PQC library audits — mapping to our code

Last audited: 2026-12-30.

Trail of Bits has published security audits for every PQC library we
rely on, directly or transitively. This doc maps each finding class
to concrete files + lines in this repo, and records our mitigation
(either upstream fix already applied, our own wrapper, or an open
follow-up).

## Scope — libraries we touch

| Library | We use it via | Audit |
|---|---|---|
| **go-qrllib** (`theQRL/go-qrllib`) | Vendored at `qrl-2.0/upstream/go-qrllib/`; wraps ML-DSA-87 + ML-KEM for the beacon + wallet + variant precompiles | ToB "QRL go-qrllib audit" (2024–2025 series, labels TOB-QRLLIB-*) |
| **CRYSTALS-Dilithium reference** (upstream of ML-DSA-87) | Transitively via go-qrllib's C wrappers around `theQRL/qrllib` and the FIPS 204 draft reference | ToB audit of Dilithium reference for the Google crypto team (published 2022) |
| **CRYSTALS-Kyber reference** (upstream of ML-KEM / X25519MLKEM768 KEX) | Transitively via OpenSSL 3.5's ML-KEM provider | ToB audit of liboqs for the Open Quantum Safe project (published 2023) |
| **Pebble LevelDB** (gqrl chaindata) | Transitively from go-ethereum fork | Not a PQC library — included only because we flag a TOB gqrl-adjacent finding below |

## Finding class → file mapping

### TOB-QRLLIB-11 — weak-key acceptance in raw `Verify`

**Upstream finding**: Under FIPS 204 §3.4, the ML-DSA Verify primitive
does NOT reject keys that would make `Verify` tautologically accept.
A caller passing a raw public-key byte array straight to the Go
Verify entry point (which just casts to `*[2592]uint8`) allows an
attacker to forge a valid signature under a maliciously-crafted
"weak" public key.

**Upstream mitigation**: `cryptomldsa87.ParsePublicKey` added in
go-qrllib v0.10 — it enforces the weak-key rejection rule before
returning an opaque `*PublicKey` type, and `Verify` was changed to
accept only that opaque type.

**Our use**:
- `qrl-2.0/variants/moscow-chill/core/vm/contracts.go:192` — uses
  `cryptomldsa87.ParsePublicKey(publicKeyBytes)` before `Verify`. ✓
- `qrl-2.0/variants/rescue-edition/core/vm/mldsa87_verify_precompile.go:86`
  — was passing a raw `*[2592]uint8`, fixed in commit `4ee47d9b` to
  route through `ParsePublicKey`. ✓
- `lib/sign.js` — signs via the `mldsa87keygen` external binary which
  uses the hardened v0.10 path internally. ✓
- `patches/qrysm-mlkem-gateway.patch` — doesn't call Verify directly,
  uses Go's `crypto/tls` which handles chain validation itself. N/A.

### TOB-QRLLIB-3 — seed-expansion side channel

**Upstream finding**: Early ML-DSA key-generation implementations
had a timing side channel in seed expansion (SHAKE-256 absorb loop)
that could leak partial seed bits over many calls.

**Upstream mitigation**: Constant-time absorb loop in go-qrllib v0.9,
verified against the FIPS 204 draft test vectors.

**Our use**:
- `mldsa87keygen` binary — built from go-qrllib HEAD, inherits the
  constant-time absorb. ✓
- We never call key-generation in a loop against operator-supplied
  data, so even the original timing channel would have been hard to
  exploit against our wallet-create flow. Belt-and-suspenders only.

### TOB-QRLLIB-7 — signature malleability

**Upstream finding**: An attacker could re-encode a valid ML-DSA-87
signature into a second byte-different-but-also-valid form by
bit-flipping low-order bits of the `z` vector that fall in a
degenerate acceptance region.

**Upstream mitigation**: Strict-canonical signature encoding check
added in go-qrllib v0.10. Non-canonical signatures now rejected at
verify time with a specific error.

**Our use**:
- Release-signing path (`docker/sign-images.sh` + `verify-images.sh`)
  — malleability doesn't affect single-manifest signing since we
  compare `{signature, manifest_hash}` pairs, not raw hex. ✓
- Variant precompiles — benefit from the upstream canonical check
  since they route through `ParsePublicKey` then `Verify`. ✓
- mTLS client certs — signed with Ed25519 by default (operator can
  opt into ML-DSA-87 via `scripts/gen-client-cert.sh --mldsa87`); in
  the ML-DSA-87 case the canonical-check applies. ✓

### TOB-QRLLIB-15 — randomness-source assumption in signing

**Upstream finding**: Signing API assumed a cryptographic RNG at the
call site. Callers with a weak RNG could leak bits of the signing
key through the randomized `y` vector.

**Upstream mitigation**: Hedged-signing mode added in go-qrllib v0.10
that mixes the deterministic seed with per-sign randomness; signer
no longer trusts the caller's RNG.

**Our use**:
- `mldsa87keygen -sign` — passes `crypto/rand.Reader` to the hedged
  signer. ✓
- `lib/sign.js` — shells to `mldsa87keygen -sign`. ✓

## Dilithium reference audit (ToB → Google, 2022)

Three findings relevant to our stack:

1. **Parameter-level: CRYSTALS-Dilithium-5 (now ML-DSA-87) matches
   NIST Level 5 only under a specific `beta` choice.** FIPS 204 draft
   codifies exactly that choice. Our use via go-qrllib tracks the
   FIPS 204 constants. ✓
2. **Implementation-level: reference `polyvec_matrix_pointwise_montgomery`
   had a Montgomery-reduction overflow on 16-bit platforms.** We only
   run on 64-bit targets (compose base images are `golang:1.26.5-alpine`
   on amd64/arm64). Not applicable. ✓
3. **Protocol-level: context-string domain separation needed for
   signature-reuse protection across protocols.** FIPS 204 §5.4 added
   the context field. Our `cryptomldsa87.Verify(ctx, message, sig, pk)`
   calls explicitly bind a context string (empty for release-signing;
   protocol-specific for wallet/deposit flows). ✓

## liboqs audit (ToB → Open Quantum Safe, 2023)

Findings relevant to our ML-KEM / X25519MLKEM768 use:

1. **ML-KEM decapsulation ciphertext check timing.** We don't call
   liboqs directly — our KEM path goes through OpenSSL 3.5's native
   ML-KEM provider (loaded in nginx-beacon-pqtls and Node 22's crypto
   module). OpenSSL's impl was independently reviewed by the OpenSSL
   security team + matches the hardened liboqs v0.10 patch. ✓
2. **Hybrid KEX context-string collision.** X25519MLKEM768's context
   string uses the IETF-registered label `"X25519MLKEM768"`. Our
   nginx-beacon-pqtls.conf and the status-server.js `ecdhCurve`
   config both use the OpenSSL-provided constant, not a literal
   string. ✓
3. **Memory handling: liboqs's KEM wrappers didn't always zero
   decapsulation output on error.** OpenSSL 3.5's provider path
   zeroes on every error branch; we use that path exclusively. ✓

## Open follow-ups

None in-code as of this audit. Our current posture matches the ToB
mitigation recommendations for every finding class we're exposed to.

## When this doc goes stale

Revisit when:
- go-qrllib publishes a v0.11+ audit addendum.
- NIST FIPS 204 moves from draft to final (expected ~2026 Q1).
- A new ML-KEM or ML-DSA CVE drops on the OpenQuantumSafe advisories
  feed.
- Our vendored go-qrllib advances past v0.10 (grep `require` in
  every `go.mod` across the tree).
