---
name: qrl-chain-reset
description: DESTRUCTIVE. Wipes chain state across one or all three stacks, regenerates genesis, re-inits gqrl chaindata, brings everything back up. Keystores under docker/data/dashboard-home/ survive. Use when a chain is stuck (fork divergence, "Too deep reorg", Pebble LOCK race) OR after a variant/chainId change.
when_to_use: Chain stuck in "Too deep reorg" after a dashboard recreate. Switching variant/chainId mid-chain (genesis hash mismatch). Pebble LOCK persisting across container restarts. Clean slate for a repeatable test.
side_effects: DESTRUCTIVE — removes all gqrl + beacon-chain state. Named volumes AND bind-mounted dirs both wiped. Operator keystores under docker/data/dashboard-home/ are preserved.
inputs:
  - target — `qrl-popup` (default), `l2-rescue`, `l2-moscow`, or `all`
---

# qrl-chain-reset

```sh
scripts/full-reset.sh                # qrl-popup only (default)
scripts/full-reset.sh l2-rescue      # single sibling
scripts/full-reset.sh all            # all three stacks
```

## What it does per stack

1. `docker compose -p <project> down -v` — stops services + removes named volumes (`qrl-bootstrap`, `beacon-nodeN-chaindata`).
2. `rm -rf docker/data[-l2-*]/{node[1-4],beacon-node[1-4],bootstrap,jwtsecret}` — bind-mount wipe. Keeps `config/`, `dashboard-home/`, `dashboard/`, `validators/`.
3. Regenerates `docker/data[-l2-*]/config/jwtsecret-node{1..4}` (fresh 32-byte each).
4. One-shot `docker run --rm` of `qrl-gqrl:$VARIANT --datadir init genesis.json` for each of the 4 nodes.
5. Deletes any lingering `LOCK` / `FLOCK` / `*.lock` files from the init step.
6. `docker compose ... up -d` — stack restarts producing from block 0.

## Manual recipe (if the script is absent or you're debugging)

```sh
docker compose -f docker/docker-compose.yaml -f docker/docker-compose.docker-sock.yaml -f docker/docker-compose.tls.yaml down -v
rm -rf docker/data/node{1,2,3,4} docker/data/beacon-node{1,2,3,4} docker/data/bootstrap docker/data/jwtsecret
mkdir -p docker/data/{jwtsecret,beacon-node{1,2,3,4}}
for i in 1 2 3 4; do mkdir -p docker/data/node$i/{gqrl,keystore}; done
openssl rand -hex 32 > docker/data/jwtsecret/jwtsecret
for i in 1 2 3 4; do
  docker run --rm \
    -v "$PWD/docker/data/node$i/gqrl:/opt/qrl/data" \
    -v "$PWD/docker/data/config:/opt/qrl/config:ro" \
    --entrypoint /opt/qrl/bin/gqrl \
    qrl-gqrl:standard \
    --datadir=/opt/qrl/data init /opt/qrl/config/genesis.json
done
find docker/data -name LOCK -o -name FLOCK -o -name "*.lock" | xargs rm -f 2>/dev/null
docker compose -f docker/docker-compose.yaml -f docker/docker-compose.docker-sock.yaml -f docker/docker-compose.tls.yaml up -d
```

## Pebble LOCK race workaround

The gqrl Dockerfile wraps the real binary with `gqrl-with-lock-clean` that rm's any stray LOCK/FLOCK before exec'ing. Fixes the Docker-Desktop-on-macOS virtiofs LOCK-lifecycle race that caused "datadir already used by another process" on fast-restart cycles.

## Verify

```sh
# Chain should be at block 0 immediately after reset, ≥ 1 within ~60s.
curl -s -X POST -H 'Content-Type: application/json' \
  --data '{"jsonrpc":"2.0","method":"qrl_blockNumber","params":[],"id":1}' \
  http://127.0.0.1:9545
```
