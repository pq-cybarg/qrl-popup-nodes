# pebble-lock-recovery

Variant-agnostic mod that patches gqrl's `qrldb/pebble` database open
path to detect and clear **stale** LOCK / FLOCK files left behind by
a previous crashed gqrl process.

## Problem

`Fatal: Failed to create the protocol stack: datadir already used by
another process` on every startup after a container crash.

Root cause: macOS Docker Desktop's virtiofs bind-mount (and some
Linux-rootless setups) don't reliably propagate the kernel `flock()`
release across the container-host filesystem boundary. The LOCK
file persists on disk even though no process is actually holding its
byte-level lock.

## What this mod does

Inserts `clearStaleLocks(file)` into `qrldb/pebble.New()` immediately
before `pebble.Open`. For each of:

- `<datadir>/LOCK`
- `<datadir>/ancient/chain/FLOCK`
- `<datadir>/ancient/state/FLOCK`

...it tries a non-blocking `flock(LOCK_EX|LOCK_NB)`. If the acquire
**succeeds**, no process is holding the lock → the file is stale and
safe to remove. If the acquire **fails** with `EWOULDBLOCK`, a live
sibling process IS holding the lock — the file is left intact and
Pebble reports the normal conflict error.

Operator visibility: `log.Warn("Recovered from stale database
locks", "count", n)` on every boot that clears at least one.

## Why this vs. the Dockerfile wrapper

The current popup-node compose workaround is an entrypoint script
that unconditionally `rm -f` LOCK files on every boot. That works
but it's a sledgehammer — a bug in the health-check could restart a
container mid-write and clobber a LOCK that's legitimately held.
This mod is surgical: legitimate concurrent holders are always
preserved.

## Stacking

This mod is **variant-agnostic**. It patches the EL database layer
which is shared across standard / moscow-chill / rescue-edition.
Install FIRST (below moscow-chill and rescue-prime):

```
standard (go-qrl base)
  + pebble-lock-recovery    ← this mod (EL infra, no precompile dep)
  + moscow-chill            : + 0x03 SHAKE256 + 0x06 ML-DSA-87 verify
  + rescue-prime            : + 0x20/0x21/0x22 zRonin precompiles
```

## Files

```
mods/pebble-lock-recovery/
├── pebble_lock.go          # new file: clearStaleLocks + isStaleLock
├── pebble.patch            # 12-line insert before pebble.Open
├── install.sh              # idempotent apply
└── CLAUDE.md               # this file
```

## Install / check

```bash
./install.sh                          # apply to qrl-2.0/upstream/go-qrl
./install.sh --variant rescue-edition # apply to a named variant tree
./install.sh --check                  # dry-run
```

`install.sh` is idempotent — re-running is a no-op (grep for
`clearStaleLocks` in the target).

## Testing

After install, in the go-qrl target:

```bash
go test -v ./qrldb/pebble/... -run TestStaleLock
```

(Companion test file is optional; the mechanism is small enough that
the existing pebble_test.go coverage + a live container-crash cycle
exercises the path adequately.)

## Upstream status

Reportable as a UX bug to theQRL/go-qrl. Similar issues filed against
go-ethereum for years without upstream fix; our mod is the
operator-side mitigation.
