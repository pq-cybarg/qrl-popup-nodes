# Our patches — qrysm + go-qrl + variants

Produced 2026-12-21 for RC1-A. Confirmed via
`git log --oneline origin/main..HEAD` on each repo and
`diff -qrN` for each variant.

---

## qrysm local commits past `origin/main` — 3

```
2c8cf1b6 go.mod: replace go-qrl with local ../go-qrl checkout
72384b3c qrl-testing-branch: initial-sync — skip empty-prefix slots on interop devnets
e066613e qrl-testing-branch: interop devnet — fix genesis-optimistic deadlock + treat deposit-contract EVM errors as soft
```

Three survivors. The original 4 qrl-testing-branch commits for 64-byte
address migration (`ba0ef3e0`, `ae6dc7fe`, `8c07ba32`, `5612e3de`) were
already superseded by upstream PR #63 per the plan-file analysis and
no longer appear on HEAD. The replacement commit `b1aae8a1` (full
multi-node sync via wire-decode audit) also is NOT in the current
3-commit list — either dropped during a prior rebase or subsumed. The
3 commits that remain on local HEAD against `origin/main` are:

| sha | subject | replay decision (deferred to RC1-B) |
|-----|---------|-------------------------------------|
| `2c8cf1b6` | go.mod replace → local `../go-qrl` | **ALWAYS KEEP** — build system wiring, not code |
| `72384b3c` | initial-sync skip empty-prefix slots (was `19df6fbc`) | VERIFY — upstream `2c2a9c0f` Fix (upstream 14063) may cover this |
| `e066613e` | interop genesis-optimistic deadlock + deposit soft-fail (was `e256ffaf`) | VERIFY — upstream may have changed interop codepaths |

## go-qrl local commits past `origin/main` — 0

Empty. Our current `b92884a3` is already a merge of upstream PR #118
and we have no cybarg-local commits on top. The `rc1-relay` branch can
reset to `origin/main` cleanly with no replay work.

---

## Variant forks — file-level diffs

Produced via `diff -qrN qrl-2.0/upstream/go-qrl qrl-2.0/variants/<name>`,
filtered to exclude `.git`, `.oci.tar`, `__pycache__`, `.DS_Store`, and
build-tooling binaries (`build/bin/*`, `build/nsis.*`, `build/ci.go`,
`build/ci-notes.md`, `build/update-license.go`, `build/goimports.sh`,
`build/checksums.txt`, `build/bin/fund`, `build/bin/gqrl`,
`build/bin/qrlkey`).

### rescue-edition — 7 code files + 2 build files

| path | intent |
|------|--------|
| `core/vm/contracts.go` | precompile table: adds 0x03=SHAKE256, 0x06=ML-DSA-87 **detached verify**, 0x20=rescuePrime, 0x21=starkVerifier, 0x22=ML-DSA-87 verify-with-addr |
| `core/vm/contracts.go.orig` | pre-patch snapshot (dropped on RC1-D clean-apply) |
| `core/vm/mldsa87_verify.go` | ML-DSA-87 verify-with-addr implementation (0x22) |
| `core/vm/mldsa87_verify_precompile.go` | detached ML-DSA-87 verify at 0x06 |
| `core/vm/mldsa87_verify_precompile_test.go` | tests for 0x06 |
| `core/vm/mldsa87_verify_test.go` | tests for 0x22 |
| `core/vm/rescue_prime.go` | Rescue Prime (Rp64_256/512) at 0x20 |
| `core/vm/rescue_prime_test.go` | Rescue Prime tests |
| `core/vm/shake256_precompile.go` | SHAKE256(x,64) at 0x03 |
| `core/vm/shake256_precompile_test.go` | SHAKE256 tests |
| `core/vm/stark_verifier.go` | STARK verifier at 0x21 for zRonin ZK proofs |
| `core/vm/stark_verifier_test.go` | STARK verifier tests |
| `params/protocol_params.go` | adds Shake256BaseGas, Shake256PerWordGas, MoscowChillMLDSA87VerifyGas, RescuePrime*Gas, MLDSA87VerifyWithAddrGas (20-line diff) |

### moscow-chill — 5 code files + 2 build files

| path | intent |
|------|--------|
| `core/vm/contracts.go` | precompile table: adds ONLY 0x03=SHAKE256, 0x06=ML-DSA-87 (subset of rescue-edition — no rescuePrime/stark) |
| `core/vm/contracts.go.orig` | pre-patch snapshot |
| `core/vm/mldsa87_verify_precompile.go` | ML-DSA-87 detached verify at 0x06 |
| `core/vm/mldsa87_verify_precompile_test.go` | tests for 0x06 |
| `core/vm/shake256_precompile.go` | SHAKE256(x,64) at 0x03 |
| `core/vm/shake256_precompile_test.go` | SHAKE256 tests |
| `params/protocol_params.go` | adds Shake256BaseGas, Shake256PerWordGas, MoscowChillMLDSA87VerifyGas (9-line diff) |

**moscow-chill is a strict subset of rescue-edition.** Both variants
place SHAKE256 at 0x03 and ML-DSA-87 detached-verify at 0x06.

### RC1 collision (see audit-overlap.md)

Go-qrl `origin/main` commit `38bbb519` **adds SHAKE256 at 0x06 and
ML-DSA-87 verify at 0x03** — the INVERSE of our variants. Upstream
moved QIP #46 into mainline. Our variants must either (a) swap to
match upstream (and become no-ops — drop them), or (b) stay inverted
(deliberate divergence, breaks interop with mainnet contracts). See
audit-overlap.md for the recommendation.

### Build/tooling files that differ (ignore for RC1-D)

Both variants have differing `build/bin/*` binaries, `build/ci.go`,
`build/checksums.txt`, `build/nsis.*`, and `build/update-license.go`.
These are built artifacts + variant-specific CI metadata, not source
patches. Exclude from the RC1-D replay.
