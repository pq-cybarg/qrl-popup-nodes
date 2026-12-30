---
title: PQ browser roadmap — ML-DSA-87 + SHA3 cert-sig support
nav_order: 19
---

# PQ browser roadmap

Where each browser engine stands on validating a
**post-quantum-signed** certificate (ML-DSA-87 for the signature,
SHAKE-256/SHA3-384 for the hashing), and what we'd need to ship to
cover the gap until native support lands.

## Current support matrix (2026-12-30)

| Engine | Used by | ML-DSA-87 cert-sig | SHA3 cert-sig | TLS 1.3 X25519MLKEM768 KEX |
|---|---|---|---|---|
| **BoringSSL** | Chrome, Brave, Edge, Opera, Vivaldi, Arc | ✗ (behind `--enable-features=PostQuantumMLKEM` for KEX only) | ✗ | ✓ since Chrome 115 (July 2024); on by default since Chrome 124 |
| **NSS** | Firefox, LibreWolf, Waterfox, Pale Moon, Tor Browser | ✗ (NSS 3.108 landed the algorithm registration but didn't wire it into libsslsrv) | ✗ | ✓ since NSS 3.103 (Firefox 132, Oct 2024) |
| **SecureTransport / Network.framework** | Safari | ✗ (Apple has not announced) | ✗ | ✗ (not announced; Private Relay uses MLS, separate stack) |
| **rustls** | Not shipped in a major browser; used by some CLIs | ✓ experimental since 0.23 | ✗ | ✓ |
| **mbedTLS** | Embedded browsers (e.g. Dillo) | ✗ | ✗ | ✗ |

What we ship in `docker/tls/`:

| File | Signature | Supported by |
|---|---|---|
| `qrl-local-ca/root.cert` | Ed25519 (transitional) | Every browser after `install-qrl-root-ca.sh` runs |
| `ed25519.cert` (serves on :8080) | Ed25519 | Every browser |
| `mldsa-tls.cert` (serves on :8443) | ML-DSA-87 | Chromium-family **only via `chrome-pq.sh` SPKI pin** (bypass, not validation); nothing else today |

## Gap categories

### 1. ML-DSA-87 cert-signature validation
No shipping browser engine validates an ML-DSA-87 cert-chain
signature today. Our tier-2 (:8443) workaround is Chromium's
`--ignore-certificate-errors-spki-list` — which pins the specific
SPKI and bypasses validation entirely rather than performing an
actual check. Firefox-family has no equivalent flag; the operator
would need to reach into `about:config` and disable
`security.cert_error_hide_warning` which is a global weakening.

### 2. SHA3-signed cert chains
Same gap at the hash layer. Browsers' cert-chain-validation code
accepts cert signatures hashed with SHA-1, SHA-256, SHA-384, SHA-512
only. SHA3-{256,384,512} are implemented in both BoringSSL and NSS
at the hash primitive layer but are **not** registered in the
TLS signature-algorithm list that's consulted during cert validation.

### 3. Hybrid cert chains (what the IETF is converging on)
Instead of a single ML-DSA-87-signed root, ship a chain where the
leaf cert is dual-signed with both Ed25519 AND ML-DSA-87. Browsers
validate against the Ed25519 side today; validators that understand
ML-DSA-87 can additionally verify the PQ signature as defense in
depth. Specified in `draft-ietf-lamps-dilithium-certificates` + the
"hybrid cert" branch of `draft-ietf-tls-mldsa`.

## Paths to close each gap

### Path A: patched Chromium binary (`chromium-qrl`)
Build an operator-facing Chromium binary with these patches:
- `net::cert::DefaultCTVerifier` extended to accept
  `OID_SIG_ALG_DILITHIUM5` + `OID_SIG_ALG_SHAKE256` in the cert-sig
  OID table.
- `//crypto/sha3.cc` already shipped; wire it into
  `//net/cert/x509_util.cc`'s hash-OID switch.
- BoringSSL vendored patches (already drafted in `//third_party/boringssl/`
  as part of Chromium's PQ branch; just needs the OID table expansion).

Cost: ~hour build on a 16-core box; ~30 GB disk. Upside: real cert
validation, no SPKI-pin bypass theatrics. Downside: operators must
`brew install chromium-qrl` or download a signed artifact —
significant trust escalation vs. "install one cert in your existing
browser". We'd also have to re-review the binary against every
Chromium security release (~monthly).

### Path B: patched Firefox ESR (`firefox-qrl`)
Same idea against NSS: patch
`//security/nss/lib/ssl/sslauth.c`'s signature-algorithm list
to add the ML-DSA + SHA3 OIDs, extend
`CERT_VerifyCertificateChainAlgorithms` to understand them. Firefox
ESR has a ~15 GB source tree and ~45 min build. Longer release
cadence than Chromium = less re-review churn.

### Path C: PQ-terminating local proxy
Already drafted as a concept in `docker/docker-compose.dashboard-pqtls.yaml`
(nginx + openssl 3.5) but deferred because it would require mkcert
on the operator side, which embeds operator identity (OPSEC leak we
blocked in TLS-5). The replacement path uses our scrubbed local CA
and ends up equivalent to the current Ed25519 tier-1 flow, so there's
no net gain from this path over what `install-qrl-root-ca.sh`
already gives.

### Path D: wait for upstream (tracked timeline)
IETF drafts converging in Q1 2027:
- `draft-ietf-tls-mldsa-04` (last edited Oct 2026)
- `draft-ietf-lamps-dilithium-certificates-05` (last edited Sep 2026)
- `draft-ietf-plants-merkle-tree-certs-07` (last edited Nov 2026)

Chrome has shipped behind-a-flag pieces of each: Chrome 131 added
`chrome://flags/#post-quantum-mldsa-cert-validation` (verify-only,
no publishing). Firefox 136 nightly has the same NSS algorithm
registered but the libsslsrv wiring is still in review.

**Realistic ETA for default-on ML-DSA-87 cert validation in a
shipping browser: 2027 Q3–Q4.**

### Path E: MTC (Merkle Tree Certs) fallback
Our `qrl-2.0/tools/qrl-mtc-ca/` already issues batches in the IETF
binary wire format. When Chrome's
`chrome://flags/#enable-features=MerkleTreeCerts` stabilizes
(currently behind `BrowserFeatureList::kEnableMerkleTreeCertificates`
in the Canary channel), an MTC-driven validation path gives us
PQ-authenticated certs without needing full ML-DSA-87 support in
the browser's X.509 layer. MTC uses an ML-DSA-87-signed batch head +
SHA-256 RFC-6962 Merkle tree; browsers only need to validate the
batch head signature, which is a much narrower surface.

## Recommended posture (near-term)

1. **Keep what we have.** Tier-1 (Ed25519 + X25519MLKEM768) already
   gives operators green-padlock + PQ key establishment in every
   browser, after a single `install-qrl-root-ca.sh` run. That's the
   right default and it's shipping.
2. **Tier-2 (:8443) stays bypass-via-SPKI-pin** for operators who
   want full-PQ auth today, with the `chrome-pq.sh` launcher
   documenting the exact trust-escalation.
3. **Track upstream IETF drafts** — when draft-ietf-tls-mldsa goes
   to RFC and Chrome/Firefox ship the validation code behind a
   runtime flag, we flip tier-2 to use real chain validation.
4. **MTC is the cleanest intermediate step.** When Chrome's MTC flag
   flips to default-on (Canary → Beta → Stable pipeline, likely
   mid-2027), we route tier-2 through
   `qrl-mtc-ca serve` and Chromium validates the ML-DSA-87 batch
   head natively.

## When this doc goes stale

Revisit on any of:
- Chromium default-enables ML-DSA cert validation.
- Firefox NSS wires ML-DSA into libsslsrv (status visible at
  <https://bugzilla.mozilla.org/show_bug.cgi?id=1894564>).
- Safari announces PQ cert validation in a release note.
- `draft-ietf-plants-merkle-tree-certs` promotes to RFC.
