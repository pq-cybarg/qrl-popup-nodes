# engine-reorg-recovery

Variant-agnostic mod that widens gqrl's
`engine_forkchoiceUpdatedV2` reorg-depth refusal under a **beacon
finality assertion** — accepts deep reorgs when the forkchoice update
carries a `FinalizedBlockHash` whose block is in our canonical tree.

## Problem

Every popup-node restart cycle where the dashboard container recreates
(even briefly) has a chance of splitting the gqrl⇄beacon engine-API
pairing. When reconnect happens:

- gqrl's local head is at block N.
- Beacon thinks canonical head is at block N - K (K could be thousands).
- Beacon sends `forkchoiceUpdatedV2(head = block@(N-K))`.
- gqrl refuses: `reorg depth K exceeds limit 32` (default).

Today's only recovery path is a FULL chain reset — wipe data dirs +
re-init genesis + bring everything back up. Harsh for an operational
blip.

## The finality-assertion loophole

Consensus-layer finality is **stronger** evidence than the EL's local
head pointer. If the beacon is telling us "block X is finalized", and
block X is in our canonical tree, then refusing to reorg to some
block `>= X.Number` is throwing away authoritative signed information
from the protocol's consensus layer.

This mod changes exactly one control-flow branch in
`qrl/catalyst/api.go:264`:

```
if api.maxReorgDepth > 0 && depth > api.maxReorgDepth {
    // OLD: always refuse.
    // NEW: if update.FinalizedBlockHash != zero AND that block
    //      is in our canonical tree, accept (log loudly). Else
    //      refuse as before.
}
```

## What it does NOT change

- If the beacon sends a deep forkchoice update WITHOUT a finality
  hash: refusal is kept (finality-less deep reorgs are the classic
  long-range attack surface).
- The operator-configurable `--engine.maxreorgdepth <N>` flag is
  unchanged — operators who want a globally higher limit can still
  set it.
- Normal shallow reorgs (depth <= limit) take the fast path as today.

## Why this vs. raising the default limit

Raising the default limit to 1 million silently accepts every deep
reorg, including maliciously-crafted ones that don't carry valid
finality assertions. This mod accepts ONLY finality-backed deep
reorgs, which is exactly the recovery scenario we care about.

## Stacking

Variant-agnostic EL infra. Stack order with the other mods:

```
standard (go-qrl base)
  + pebble-lock-recovery    : stale LOCK cleanup
  + engine-reorg-recovery   ← this mod (finality-gated deep reorg)
  + moscow-chill            : + 0x03 SHAKE256 + 0x06 ML-DSA-87 verify
  + rescue-prime            : + 0x20/0x21/0x22 zRonin precompiles
```

## Install / check / uninstall

```bash
./install.sh                          # apply to qrl-2.0/upstream/go-qrl
./install.sh --variant rescue-edition # apply to a named variant
./install.sh --check                  # dry-run
./install.sh --uninstall              # revert the patch cleanly
```

Idempotent — the script greps for the `engine-reorg-recovery` marker
comment in the patched file and no-ops on re-run.

## Upstream reporting

Reportable class: "engine-API resync path for an EL that's drifted
beyond reorg-depth limit." This is a UX issue in both geth and all
forks — the refusal is correct behavior for the classic Ethereum
reorg scenario but arguably too strict for the QRL 2.0 popup-node
recovery case. Worth filing upstream against theQRL/go-qrl with a
reference to this mod as the proposed fix.
