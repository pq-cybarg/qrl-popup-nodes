---
title: First run — zero to a producing chain
nav_order: 2
---

# First run — zero to a producing chain

This walkthrough takes a fresh clone of `qrl-popup-nodes` to a running
popup-node stack with block production on all three variants. Everything
runs locally — no mainnet keys, no public ports.

## Prerequisites

| Tool | Version | Notes |
|---|---|---|
| Docker Desktop (or Podman 4.9+) | 25.x / 4.9+ | `docker info` must answer. Memory ≥ 4 GB. |
| OpenSSL | 3.5+ | For local CA + mTLS certs. Pre-installed on macOS 14+. |
| macOS / Linux / WSL | any | Windows-native unsupported for compose bring-up. |
| disk space | 10 GB free | `df -h .` before you start. |

Clone + enter:

```sh
git clone https://github.com/pq-cybarg/qrl-popup-nodes.git
cd qrl-popup-nodes
```

## 1. First-time setup (run once)

```sh
# Generate .env, jwtsecrets, data directories for the primary stack.
bash docker/configure.sh

# Generate the TLS cert the dashboard serves on :8080 and the local CA.
bash docker/gen-tls-cert.sh
```

What this creates (none of these are checked into git):

- `docker/.env` — compose variables: `QRL_CHAIN_ID=32333`, `QRL_VARIANT=standard`, port overrides, etc.
- `docker/data/` — bind-mounted directories for chain state: `node[1-4]/`, `beacon-node[1-4]/`, `dashboard-home/`.
- `docker/tls/{cert.pem,key.pem}` — Ed25519 leaf signed by the local CA.
- `docker/tls/qrl-local-ca/` — the scrubbed-subject local CA + its private key (operator-only, `chmod 0600`).
- `docker/tls/mldsa-tls.{cert,key}` — pure ML-DSA-87 self-signed cert for the full-PQ tier (`:8443`).

## 2. Build the images

The compose stack builds four images from source: `qrl-gqrl`, `qrl-beacon`, `qrl-validator`, `qrl-dashboard`.

```sh
docker compose -f docker/docker-compose.yaml build
```

Then tag the built gqrl image for the variant selector (see [Gotcha #1](#gotchas)):

```sh
docker tag qrl-popup-gqrl-node1:latest qrl-gqrl:standard
```

For the two experimental variants (optional):

```sh
docker tag qrl-popup-gqrl-node1:latest qrl-gqrl:rescue-edition
docker tag qrl-popup-gqrl-node1:latest qrl-gqrl:moscow-chill
```

## 3. Bring up the primary stack (`qrl-popup`, chainId 32333)

```sh
docker compose \
    -f docker/docker-compose.yaml \
    -f docker/docker-compose.docker-sock.yaml \
    -f docker/docker-compose.tls.yaml \
    up -d
```

Overlay reference:

| Overlay | Purpose |
|---|---|
| `docker-compose.yaml` | Base: 4× gqrl, 4× beacon, 1× validator, 1× dashboard, 1× bootstrap. |
| `docker-compose.docker-sock.yaml` | Mounts the host docker socket so the dashboard can list containers + run compose reset. |
| `docker-compose.tls.yaml` | PQ TLS listeners on dashboard + beacon REST (PQ-terminating nginx sidecar). |
| `docker-compose.hardened.yaml` | Read-only rootfs + cap-drop:ALL + no-new-privs for every service. |
| `docker-compose.seccomp.yaml` | Custom seccomp profiles that deny `ptrace`, `mount`, keyring syscalls. |
| `docker-compose.podman.yaml` | Rootless Podman adjustments (keep uid/gid, strip docker-sock mount). |
| `docker-compose.rescue.yaml` | Variant override: chainId 32334, rescue-edition image, port shift +100. |
| `docker-compose.moscow-chill.yaml` | Variant override: chainId 32335, moscow-chill image, port shift +200. |

Wait for healthy:

```sh
until [ "$(docker ps --filter label=com.docker.compose.project=qrl-popup \
                    --filter health=healthy --format '{{.Names}}' | wc -l)" -ge 9 ]; do
    sleep 2
done
```

Open the dashboard: <http://127.0.0.1:8080/>

For a browser green padlock, install the local CA (one-time sudo prompt):

```sh
scripts/install-qrl-root-ca.sh
```

## 4. Verify block production

```sh
# Execution layer block number (should advance every ~60 seconds).
curl -s -X POST -H 'Content-Type: application/json' \
    --data '{"jsonrpc":"2.0","method":"qrl_blockNumber","params":[],"id":1}' \
    http://127.0.0.1:9545

# Beacon head slot + sync state.
curl -s http://127.0.0.1:8080/api/validator/summary

# Validator duties (needs beacon + validator healthy).
docker logs qrl-validator --tail 20 | grep -E 'attestation|duty|Submitted'
```

Expected at ~5 minutes of uptime:

- `qrl_blockNumber` → `0x5+` (block 5 or higher).
- `/api/validator/summary` → `active: 4, total: 4, finalized epoch >= 1`.
- Validator log → `Submitted new attestation` per epoch.

## 5. (optional) Bring up the l2 sibling stacks

Each sibling is a fully isolated compose project — separate volumes,
separate chain state, separate ports.

### l2-rescue (chainId 32334 — rescue-edition variant)

```sh
# One-time: re-tag the dashboard image for the l2-rescue compose project.
docker tag qrl-popup-dashboard:latest l2-rescue-dashboard:latest

QRL_DATA_DIR=./data-l2-rescue \
QRL_VARIANT=rescue-edition \
QRL_CHAIN_ID=32334 \
docker compose -p l2-rescue \
    -f docker/docker-compose.yaml \
    -f docker/docker-compose.docker-sock.yaml \
    -f docker/docker-compose.rescue.yaml \
    up -d
```

Dashboard: <http://127.0.0.1:8180/>. Execution RPC: `:9745`.

### l2-moscow (chainId 32335 — moscow-chill variant)

```sh
docker tag qrl-popup-dashboard:latest l2-moscow-dashboard:latest

QRL_DATA_DIR=./data-l2-moscow \
QRL_VARIANT=moscow-chill \
QRL_CHAIN_ID=32335 \
docker compose -p l2-moscow \
    -f docker/docker-compose.yaml \
    -f docker/docker-compose.docker-sock.yaml \
    -f docker/docker-compose.moscow-chill.yaml \
    up -d
```

Dashboard: <http://127.0.0.1:8280/>. Execution RPC: `:9945`.

## 6. Full reset

When you need a clean chain (variant change, corrupted state, debugging):

```sh
scripts/full-reset.sh
```

This stops all three stacks, removes **all** chain-data volumes (named
+ bind-mounted) and jwtsecrets, then regenerates the genesis block
from `qrl-2.0/configs/localnet/genesis-template.json`. Keystores under
`docker/data/dashboard-home/` survive.

## Gotchas

1. **`qrl-gqrl:$VARIANT` image tag isn't auto-created by `docker compose build`.** Compose builds images as `<project>-<service>:latest` (e.g. `qrl-popup-gqrl-node1:latest`), but `docker-compose.yaml` references them as `qrl-gqrl:${QRL_VARIANT}`. Re-tag after each rebuild: `docker tag qrl-popup-gqrl-node1:latest qrl-gqrl:$QRL_VARIANT`.

2. **`genesis-template.json` chainId must match `.env QRL_CHAIN_ID`.** If they disagree, gqrl defaults to mainnet chainId=1 and the beacon can never finalize. `configure.sh` sets both to the same value; a manual edit to `.env` must be mirrored in the template.

3. **Full reset wipes named volumes too.** The compose stack has both bind-mounted dirs (`docker/data/`) and named volumes (`beacon-nodeN-chaindata`, `qrl-bootstrap`). `docker compose down` only removes named volumes with `-v`; `full-reset.sh` handles both.

4. **`gqrl init` arg order.** RC1 gqrl needs `--datadir` BEFORE `init`, not after: `gqrl --datadir /opt/qrl/data init /path/to/genesis.json`. Compose handles this correctly; only matters if you run it by hand.

5. **Dashboard HTTP suppression under TLS overlay.** When `QRL_TLS_CERT` is set, the dashboard binds TLS on `:8080` + `:8443` and does **not** accept plain HTTP on `:8080`. Set `QRL_HTTP_ENABLE=1` to override (not recommended — the TLS overlay is the point).

6. **mTLS on mutating endpoints.** With `QRL_TLS_CLIENT_CA` set (default in the TLS overlay), `POST /api/wallet/*`, `/api/release/*`, `/api/compose/reset`, `/api/tls/gen-cert`, and `/api/zond/reset` all require a client cert signed by the local CA. Issue one with `scripts/gen-client-cert.sh operator-alice`.

## Where to look next

- `docs/tls-strategy.md` — three-tier TLS explainer (browser compat, full-PQ, future MTC).
- `docs/cnsa-hash-audit.md` — hash + MAC compliance scorecard.
- `docs/rc1-relay/` — RC1 upstream rebase notes + patch catalog.
- `CLAUDE.md` — repo architecture overview (two blockchains, variant tree, port allocation).
