# RC1 upstream diff — qrysm + go-qrl

Produced 2026-12-21 for RC1-A. Source: `/tmp/rc1-qrysm-log.txt` (379 lines)
and `/tmp/rc1-go-qrl-log.txt` (496 lines), both `git log --oneline origin/dev..origin/main`.

RC1 is **not tagged**; it lives on `origin/main` of both upstream repos. qrysm
`origin/main` is **378 commits** ahead of `origin/dev`; go-qrl `origin/main`
is **495 commits** ahead.

---

## qrysm (378 commits)

Upstream HEAD: `493ff551`. Shape: dominated by audit-driven PRs + 36 commits
labelled `fix(forkchoice)` (Prysm-upstream backports).

### Audit-driven fixes — 20 PRs

All from `DigitalGuards/fix/*` branches. QRL's RC1 audit coverage.

| PR  | branch | focus |
|-----|-------|-------|
| 100 | `fix/blockchain-test-clear-caches` | test-cache hygiene |
| 102 | `fix/voluntary-exit-chain-config` | chain-config path in exits |
| 118 | `fix/best-matching-att-bitcount` | att aggregation |
| 119 | `fix/pending-atts-byte-limit` | DoS bound on pending atts |
| 120 | `fix/execution-empty-block-hash` | empty-block-hash guard |
| 121 | `fix/gateway-max-body-size` | gateway DoS bound |
| 122 | `fix/proposer-rebuild-unknown-payload` | proposer rebuild safety |
| 123 | `fix/validator-duty-dependent-roots` | duty root consistency |
| 124 | `fix/validator-prune-mmap-copy` | prune/mmap data race |
| 125 | `fix/rewards-attestations-dos-dedup` | rewards dedup DoS |
| 126 | `fix/keystore-import-and-randao-cleanup` | keystore + RANDAO prune |
| 127 | `fix/synccommittee-aggregation-and-races` | sync-committee data races |
| 128 | `fix/sync-pending-queue-bounds-and-rpc-timeout` | sync bounds + timeouts |
| 129 | `fix/beacon-rest-bounds-and-nil-guards` | REST bounds + nil guards |
| 131 | `fix/validator-proposer-settings-atomic` | atomic proposer settings |
| 132 | `fix/keymanager-fee-recipient-address` | Q-prefix fee recipients |
| 133 | `fix/engine-numeric-widths` | uint256 fee widths |
| 130 | `fix/validator-slashing-import-and-gaslimit-guards` | slash-import + gas |
| 135 | `fix/proposer-test-preset` | proposer test preset |
| 136 | `fix/deduplicate-imported-attestations` | att dedup |

### Backports from Prysm / go-ethereum upstream — 36 + 78 + 15 commits

- **`fix(forkchoice)`** — 36 commits. Backports of Prysm forkchoice fixes.
- **`Fix: (upstream NNNNN)`** — 78 commits. Prysm issue-numbered backports.
- **`fix: …`** (generic) — 15 commits.

Representative strict panic fixes relevant to our prior validator crash loop:

- `5103d904` Fix (upstream 13117) Add zero length check on indices during NextSyncCommitteeIndices
- `2c2a9c0f` Fix (upstream 14063) api fix for panic on unsynced unfound block ← matches our symptom
- `59ffe89d` Fix (upstream 16152) throw 503 error when attestation+sync-committee called on syncing node
- `f7acdaf4` Fix (upstream 16916) Evict per-peer RPC rate-limiter buckets on disconnect

### Non-audit merge PRs — 11

- `#137` jplomas/test/first-repair-assertions
- `#134` jplomas/main
- `#115/#114/#113/#111` cyyber/main (routine syncs)
- `#124` rgeraldes24/feat/rewards-inactivity-field
- `#123` rgeraldes24/feat/rewards-inactivity-field (dup number?)
- `#112` rgeraldes24/deps/go-qrl-pr288
- `#103` rgeraldes24/fix/onblockbatch-gocognit
- `#98` rgeraldes24/ci/bazel-tests

### Internal bug fixes by subsystem — 122 commits

`fix(ssz)` 5, `fix(state)` 5, `fix(crypto)` 4, `fix(config)` 19,
`fix(blockchain)` 17, `fix(execution)` 10, `fix(proto)` 4,
`fix(db,stategen,slasher)` 3, plus misc (`fix(interop,deposit)`,
`fix(p2p)` etc).

Critical config-touching fixes:

- `857c7550` fix(config): enforce four-byte genesis fork versions
  (our `0x20000089` is 4 bytes — OK)
- `a1c4b887` deps,deposit: bump go-qrl to ae7ac66 and rebuild the deposit
  contract for keccak-512 selectors and event topics
- `0043425d` deposit: rebuild deposit contract bytecode with hypc 0.4.0
- `666011e0` deposit: rebuild deposit contract bytecode for 64-byte randao commitment
- `ea40ed81` fix(interop,deposit): correct deposit contract genesis storage,
  rebuild bytecode with hypc 0.3.1
- `e9984fcd` **Raise MinDepositAmount to 2000 QRL** — validator stake floor changed

### Features / refactors

- `67e10443` Set SlotsPerArchivedPoint to 10112 slots (~7 days)
- `1643f2b3` CI/bazel-tests lint workflow
- `37582f70`, `6dc4f55e`, `427e13be` gofmt + lint sweeps

---

## go-qrl (495 commits)

Upstream HEAD: `7fc53750`. Shape: 13 DigitalGuards PRs + 29 `[UPSTREAM]`
backports + 30+ cyyber routine syncs. Heavier in `core/rawdb` (19),
`trie` (13), `core/vm` (10), `qrl/downloader` (9).

### Audit-driven fixes — 14 PRs

13 DigitalGuards + 1 Srizdebnath fork (a DigitalGuards contributor's branch).

| PR  | branch | focus |
|-----|-------|-------|
| 126 | Srizdebnath/`fix/pqc-verify-isolation-and-dedup` | **PQC verify precompile dedup** |
| 131 | DigitalGuards/`fix/rpc-getlogs-bounds` | getLogs DoS bound |
| 132 | DigitalGuards/`fix/txpool-nolocals-default` | txpool nolocals default |
| 134 | DigitalGuards/`fix/block-cache-byte-limit` | block-cache byte cap |
| 135 | DigitalGuards/`fix/pathdb-preserve-lower-buffer` | pathdb buffer safety |
| 138 | DigitalGuards/`fix/rpc-accesslist-estimate-timeout` | RPC estimate timeout |
| 139 | DigitalGuards/`fix/snap-storage-ranges-bounds` | snap storage bounds |
| 140 | DigitalGuards/`fix/txpool-p2p-validation-order` | txpool validation ordering |
| 141 | DigitalGuards/`fix/gasprice-feehistory-bounds` | feeHistory bounds |
| 142 | DigitalGuards/`fix/vm-rpc-catalyst-defensive-guards` | VM / catalyst guards |
| 143 | DigitalGuards/`fix/graphql-block-and-log-bounds` | GraphQL bounds |
| 148 | DigitalGuards/`fix/console-block-selectors` | console block selectors |
| 214 | DigitalGuards/`fix/conformance-storage-key-vectors` | conformance tests |
| 216 | DigitalGuards/`feat/conformance-cross-runner` | conformance runner (feature) |

### `[UPSTREAM]` / upstream/go-ethereum backports — 29 commits

Spread across `core/rawdb`, `rlp`, `trie`, `qrl/downloader`,
`qrl/catalyst`. Noteworthy:

- `881ac87e` Merge PR #332 rgeraldes24/upstream/go-ethereum-29023
- `15a105bd` Merge PR #264 rgeraldes24/upstream/agents-md
- 9 commits prefixed `[UPSTREAM] rlp`

### cyyber / jplomas / rgeraldes24 / adamtka42 — 28 merge PRs

Routine syncs from cyyber upstream (30+ PRs #87-#153). Includes:

- `b3ab0869` cyyber/fix/graphql-request-budgets (collab with audit)
- `62033053` cyyber/fix/log-response-concurrency
- `1a508b97` cyyber/fix/log-query-bounds-followup
- `27cc5601` cyyber/sendtx-locals-tip-exemption
- `c12f5970` cyyber/freezer-flush-offset
- `acfb4087` **adamtka42/migrate-64-byte-addresses** (PR #47) — official 64-byte migration (superseded our local forks)
- `d4f0d2ef` rgeraldes24/fix/required-fields-1a-sanity-check
- `01f09336` rgeraldes24/fix/sync-progress-done
- `e2b2c98e` rgeraldes24/cleanup/qrl-peer-head
- `b6ca773e` rgeraldes24/fix/rpc-receipt-status-only
- `1cd3f212` akhmadzaki/fix/clef-gendoc-segfault

### Critical commits for our variants / chain config

- `38bbb519` **feat(vm): add SHAKE256 at 0x06 and the 64-byte ML-DSA-87
  frame at 0x03 (#244)** — QIP #46 precompile layout, INVERSE of our
  moscow-chill variant. See audit-overlap.md for the collision.
- `a4e3da57` core/vm, go.mod: go-qrllib v0.10.0 and ParsePublicKey in
  the ML-DSA-87 precompile — validating public-key parsing hardens 0x03.
- `cb5882f1` fix: bump go-qrllib to v0.9.2 and validate ML-DSA-87 keys
  in the verify precompile.
- `bc4229bd` fix(crypto): reject universally forgeable all-zero-t1
  ML-DSA-87 public keys.
- `7915a131` core/txpool, qrl/protocols/qrl: run cheap tx checks before
  ML-DSA-87 verify and cap tx announcements.
- `b2c3a396` **Fix: Testnet V2 network id** — RC1 bumped the testnet
  network id. Our `.env` `QRL_NETWORK_ID=32333` may conflict.
- `871198a6` **Fix: Testnet ChainID** — RC1 bumped the testnet chain id
  too. Our genesis-template.json `chainId: 32333` likely needs alignment.

### Features / refactors — ~130 commits

`core/rawdb` 19, `trie` 13, `core/vm` 10 (includes QIP #46 and the
ParsePublicKey hardening), `qrl/downloader` 9, `qrl/catalyst` 9,
`cmd/qrvm` 7, `p2p/discover` 7, `internal/qrlapi` 6, `rpc` 6, plus
subsystem churn across `core/state`, `core/txpool`, `qrl/tracers`,
etc.
