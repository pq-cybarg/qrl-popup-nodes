#!/bin/bash
# pebble-lock-recovery mod installer
#
# Patches gqrl's Pebble database open path to automatically detect
# and clear stale LOCK / FLOCK files left behind by a previous
# crashed gqrl process on macOS Docker Desktop (virtiofs) or
# Linux-rootless setups where kernel flock() release does not
# propagate cleanly across the container-host FS boundary.
#
# This mod is VARIANT-AGNOSTIC — it applies cleanly to standard,
# moscow-chill, and rescue-edition because all three share the same
# qrldb/pebble package from go-qrl upstream. Stacks BELOW moscow-chill
# and rescue-prime in the install order (pure EL infra, no precompile
# dependency).
#
# Layering order when all three compose:
#
#   standard (go-qrl base)
#     + pebble-lock-recovery    ← this mod: stale-LOCK detector
#     + moscow-chill            : + 0x03 SHAKE256 + 0x06 ML-DSA-87 verify
#     + rescue-prime            : + 0x20 Rescue Prime + 0x21 STARK + 0x22 verify-with-addr
#
# Usage:
#   ./install.sh                          # install into qrl-2.0/upstream/go-qrl
#   ./install.sh /path/to/go-qrl          # install into a specific checkout
#   ./install.sh --variant rescue-edition # install into a named variant tree
#   ./install.sh --check                  # dry-run, print what would change

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# mods/ lives at repo root; qrl-2.0/ is a sibling dir.
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
QRL_ROOT="$REPO_ROOT/qrl-2.0"

MODE=install
TARGET=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --check)           MODE=check;  shift ;;
        --variant)         TARGET="$QRL_ROOT/variants/$2"
                           # Fall through to --target semantics; QRL_ROOT is qrl-2.0
                           shift 2 ;;
        --target|-t)       TARGET="$2"; shift 2 ;;
        -h|--help)
            sed -n '2,27p' "$0"; exit 0 ;;
        *)
            if [[ -z "$TARGET" && ! "$1" =~ ^-- ]]; then TARGET="$1"; shift
            else echo "unknown: $1" >&2; exit 2
            fi ;;
    esac
done

if [[ -z "$TARGET" ]]; then
    TARGET="$QRL_ROOT/upstream/go-qrl"
    echo "Target: $TARGET (default upstream/go-qrl)"
else
    echo "Target: $TARGET"
fi

[[ -d "$TARGET/qrldb/pebble" ]] || { echo "not a go-qrl tree: $TARGET/qrldb/pebble missing" >&2; exit 1; }

# Check whether the patch is already applied — idempotent.
if grep -q "clearStaleLocks" "$TARGET/qrldb/pebble/pebble.go" 2>/dev/null; then
    echo "  pebble-lock-recovery: already installed, skipping."
    exit 0
fi

if [[ "$MODE" == check ]]; then
    echo "  pebble-lock-recovery: would install"
    echo "  files:"
    echo "    + $TARGET/qrldb/pebble/pebble_lock.go (new file)"
    echo "  patches:"
    echo "    ~ $TARGET/qrldb/pebble/pebble.go (insert clearStaleLocks call before pebble.Open)"
    exit 0
fi

# Copy the new .go file
cp "$SCRIPT_DIR/pebble_lock.go" "$TARGET/qrldb/pebble/pebble_lock.go"
echo "  + $TARGET/qrldb/pebble/pebble_lock.go"

# Apply the patch
(cd "$TARGET" && patch -p1 < "$SCRIPT_DIR/pebble.patch") > /dev/null
echo "  ~ $TARGET/qrldb/pebble/pebble.go (patched)"

# Sanity: the resulting file compiles
if command -v go >/dev/null 2>&1; then
    if (cd "$TARGET/qrldb/pebble" && go build .) 2>/dev/null; then
        echo "  build check: OK"
    else
        echo "  build check: FAILED — see above" >&2
        exit 1
    fi
fi

echo "pebble-lock-recovery installed ✓"
