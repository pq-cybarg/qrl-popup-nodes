# Audit overlap — our security fixes vs RC1

Produced 2026-12-21 for RC1-A. For each of our prior repo-side security-
fix commits, we check whether RC1 covers the same ground, and render
one verdict:

- **DROP ours** — upstream fixed it; our commit is dead code against RC1.
- **KEEP ours** — upstream didn't touch this area.
- **MERGE** — same intent, different code path; manual reconciliation.

## Repo-side commits reviewed

| sha | subject | verdict | evidence |
|-----|---------|---------|----------|
| `39e29853` | dashboard: close CORS/CSRF/CSP/rate-limit cliff | **KEEP ours** | RC1 grep for CORS/CSRF/CSP → 0 hits on either repo. Rate-limiter touches found but are peer-RPC bucket eviction (`f7acdaf4` Fix upstream 16916) — orthogonal to our dashboard-side rate-limit. Our fix lives in `status-server.js`; upstream has no dashboard. |
| `5084f9be` | adversarial review: 6 fixes on MTC/TLS/LSM/opsec surface | **KEEP ours** | RC1 grep for `lsm/seccomp/apparmor/selinux` → 0 hits; `mtc` → 0 hits; `pq-tls` → 0 hits. These are host-OS hardening and PQ-TLS artifacts shipped in our repo (not upstream repos). Upstream has unrelated ML-DSA-87 crypto hardening in qrysm (e92f4db3, face1cc8, 3b816311, f767a2b9) — that touches on-chain primitives, not control-plane TLS. |
| `bb7f83bb` | root-cause repeated crashes + ship mitigations (resource-limits, beacon-volume overlay, docs) | **KEEP ours** | Operator-env concern (Docker VM sizing, BoltDB mmap on VirtioFS, cache-growth in interop). No upstream equivalent: this is a popup-nodes operator doc + compose overlays, not upstream code. |
| `9935b71b` | harden alpine images against CVE-2026-123158 (sshole) | **KEEP ours** | Base-image hygiene (apk upgrade + digest refresh) in our Dockerfiles. Upstream has no Dockerfiles for us to compare against. |

## Scope of analysis

The review also grep'd RC1 commits for keywords that could hint at
overlap we hadn't anticipated:

- `cors|csrf|csp|rate.?limit` → only 2 hits in qrysm, both peer-RPC bucket
  eviction (unrelated to our dashboard CORS/CSRF/CSP/rate-limit fixes).
- `ml.?kem|ml.?dsa|mtc|pq.?tls|post.?quantum.?tls` → 9 hits total.
  Most are ML-DSA-87 **primitive** hardening (nil-safety, weak-key
  rejection, panic-on-malformed signatures). None are MTC or PQ-TLS
  control-plane work. Our MTC CA + PQ-TLS listener + hybrid cert flow
  in `docker/`/`docs/`/`status-server.js` is unique.
- `seccomp|apparmor|selinux` → 0 hits. Our popup-node LSM profiles
  under `docker/apparmor/` + `docker/selinux/` have no upstream peer.
- `\bpqc|dilithium` → 1 hit (`6743267c` Srizdebnath PR #126 on go-qrl
  for pqc-verify isolation + dedup). That's an on-chain precompile
  behavior change; we didn't ship a competing fix.

## Verdict counts

- **DROP ours**: 0
- **KEEP ours**: 4
- **MERGE**: 0

All four of our prior repo-side security-fix commits survive RC1 as-is.
They touch dashboard, control-plane TLS, host-OS hardening, and
operator-env docs — none of which have upstream peers.

## Surprises (collisions requiring manual resolution)

**go-qrl `38bbb519` adds SHAKE256 at 0x06 and the 64-byte ML-DSA-87
frame at 0x03 (QIP #46, PR #244).** This is the INVERSE of the layout
our moscow-chill and rescue-edition variants use, where SHAKE256 is at
0x03 and ML-DSA-87 is at 0x06.

Our variants were cut before QIP #46 settled on the final numbering.
Upstream has now standardized on 0x03=ML-DSA-87, 0x06=SHAKE256. For
RC1-D the choices are:

1. **Align with upstream.** Swap each variant's precompile addresses
   so 0x03=ML-DSA-87 (matching mainnet) and 0x06=SHAKE256. Dead-code
   the variant's own precompile table override — upstream now has
   what the variant intended, at the correct addresses. The variant
   name survives only as a build/branding distinction; functionally
   it collapses to mainline.
2. **Keep the inversion as deliberate divergence.** moscow-chill and
   rescue-edition stay distinct from mainnet. Contracts deployed
   against these variants that call 0x03 or 0x06 will not interop
   with mainnet. Variants become niche test-vectors, not candidates
   for hub-and-spoke L2 deployment.

**Recommendation**: option 1 (align with upstream). The variants were
exploratory; upstream has now committed to the canonical layout. Only
rescue-edition's genuinely-unique precompiles (0x20 rescuePrime,
0x21 starkVerifier, 0x22 ML-DSA-87 verify-with-addr) survive as a
differentiator — those don't collide with QIP #46 and stay as-is.

## Additional RC1 config changes to flag for RC1-E

These are not audit-overlaps with our commits but will require repo-side
alignment in RC1-E:

- `b2c3a396` + `871198a6` — **Testnet V2 network id + ChainID**.
  RC1 bumped both. Our `QRL_NETWORK_ID=32333` and
  `genesis-template.json chainId: 32333` may need to change to match
  the official RC1 testnet numbers.
- `a1c4b887` + `0043425d` + `666011e0` + `ea40ed81` — **Deposit
  contract rewritten** (hypc 0.4.0, keccak-512 selectors, 64-byte
  randao commitment). Our `genesis-template.json` deposit storage
  is likely incompatible with the new bytecode.
- `e9984fcd` — **MinDepositAmount raised to 2000 QRL**. Any validator
  bring-up flow that assumes <2000 QRL deposits will fail.
- `857c7550` — fix(config): enforce four-byte genesis fork versions.
  Our `GENESIS_FORK_VERSION=0x20000089` is 4 bytes — PASSES.
- `67e10443` — SlotsPerArchivedPoint set to 10112 (~7 days). Our
  `config.yml` may inherit — review in RC1-E.
