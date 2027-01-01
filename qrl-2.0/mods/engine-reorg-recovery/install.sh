#!/bin/bash
# engine-reorg-recovery mod installer
#
# Widens gqrl's engine_forkchoiceUpdatedV2 reorg-depth refusal when
# the beacon ALSO asserts finality for an ancestor of the proposed
# head. Accepts the deep reorg, logs it loudly, and proceeds.
#
# Without this mod: a brief gqrl⇄beacon engine-API drop during a
# container restart can leave gqrl's local head ahead of what beacon
# thinks is canonical. Beacon tries to reorg gqrl back to its (older)
# view, gqrl refuses with "reorg depth N exceeds limit 32", stack
# gets wedged until a full chain reset. We've hit this multiple times
# in the popup-node bring-up cycle.
#
# With this mod: if the beacon's forkchoice update carries a
# FinalizedBlockHash AND that finalized block is in our canonical
# tree, the deep reorg is accepted (finality assertion is stronger
# evidence than local head pointer). Standard refusal still applies
# for reorg requests that carry no finality assertion.
#
# Variant-agnostic (patches engine API path which is shared across
# standard / moscow-chill / rescue-edition). Stacks below the
# precompile mods.
#
# Usage:
#   ./install.sh                          # apply to qrl-2.0/upstream/go-qrl
#   ./install.sh --variant rescue-edition
#   ./install.sh --check                  # dry-run
#   ./install.sh --uninstall              # revert the patch

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
QRL_ROOT="$REPO_ROOT/qrl-2.0"

MODE=install
TARGET=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --check)       MODE=check;     shift ;;
        --uninstall)   MODE=uninstall; shift ;;
        --variant)     TARGET="$QRL_ROOT/variants/$2"; shift 2 ;;
        --target|-t)   TARGET="$2"; shift 2 ;;
        -h|--help)     sed -n '2,29p' "$0"; exit 0 ;;
        *) if [[ -z "$TARGET" && ! "$1" =~ ^-- ]]; then TARGET="$1"; shift; else echo "unknown: $1" >&2; exit 2; fi ;;
    esac
done

if [[ -z "$TARGET" ]]; then
    TARGET="$QRL_ROOT/upstream/go-qrl"
fi
echo "Target: $TARGET"

[[ -f "$TARGET/qrl/catalyst/api.go" ]] || { echo "not a go-qrl tree: qrl/catalyst/api.go missing" >&2; exit 1; }

# Idempotency check
if grep -q "engine-reorg-recovery" "$TARGET/qrl/catalyst/api.go" 2>/dev/null; then
    if [[ "$MODE" == uninstall ]]; then
        echo "  reverting patch..."
        (cd "$TARGET" && patch -R -p1 < "$SCRIPT_DIR/engine_reorg.patch") > /dev/null
        echo "  reverted."
        exit 0
    fi
    echo "  engine-reorg-recovery: already installed, skipping."
    exit 0
fi

if [[ "$MODE" == uninstall ]]; then
    echo "  engine-reorg-recovery: not installed, nothing to revert."
    exit 0
fi

if [[ "$MODE" == check ]]; then
    echo "  engine-reorg-recovery: would patch"
    echo "  files:"
    echo "    ~ $TARGET/qrl/catalyst/api.go (widen reorg refusal under beacon finality)"
    exit 0
fi

(cd "$TARGET" && patch -p1 < "$SCRIPT_DIR/engine_reorg.patch") > /dev/null
echo "  ~ $TARGET/qrl/catalyst/api.go (patched)"

# Sanity — resulting package compiles
if command -v go >/dev/null 2>&1; then
    if (cd "$TARGET/qrl/catalyst" && go build .) 2>/dev/null; then
        echo "  build check: OK"
    else
        echo "  build check: FAILED — see above" >&2
        exit 1
    fi
fi

echo "engine-reorg-recovery installed ✓"
