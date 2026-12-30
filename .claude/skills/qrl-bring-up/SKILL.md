---
name: qrl-bring-up
description: Bring up a popup-node stack via docker compose with the right overlay set. Three stacks ship: qrl-popup (chainId 32333), l2-rescue (32334), l2-moscow (32335). Each selects a combination of overlays — base + docker-sock + tls + hardened + seccomp + podman.
when_to_use: After qrl-configure + qrl-build, operator wants a running stack. Switching overlays (e.g. adding hardened + seccomp). Bringing up a sibling L2 stack.
side_effects: write — creates docker containers, binds ports (8080/8180/8280 dashboard, 9545/9745/9945 exec, 3600/3700/3800 beacon REST). Reads docker/.env for QRL_VARIANT + port overrides.
inputs:
  - QRL_DATA_DIR (env) — `./data`, `./data-l2-rescue`, or `./data-l2-moscow`. Isolates the stack's bind-mounted chain state.
  - QRL_CHAIN_ID (env) — must match the stack's genesis template.
  - Compose project name (via `-p`) — `qrl-popup`, `l2-rescue`, or `l2-moscow`.
---

# qrl-bring-up

## Primary stack (qrl-popup, chainId 32333)

```sh
docker compose \
  -f docker/docker-compose.yaml \
  -f docker/docker-compose.docker-sock.yaml \
  -f docker/docker-compose.tls.yaml \
  up -d
```

## l2-rescue (chainId 32334)

```sh
QRL_DATA_DIR=./data-l2-rescue QRL_CHAIN_ID=32334 \
docker compose -p l2-rescue \
  -f docker/docker-compose.yaml \
  -f docker/docker-compose.docker-sock.yaml \
  -f docker/docker-compose.rescue.yaml \
  up -d
```

## l2-moscow (chainId 32335)

```sh
QRL_DATA_DIR=./data-l2-moscow QRL_CHAIN_ID=32335 \
docker compose -p l2-moscow \
  -f docker/docker-compose.yaml \
  -f docker/docker-compose.docker-sock.yaml \
  -f docker/docker-compose.moscow-chill.yaml \
  up -d
```

## Overlay catalog

| Overlay | Adds |
|---|---|
| `docker-compose.yaml` | Base: 4× gqrl, 4× beacon, 1× validator, 1× dashboard, 1× bootstrap-fetcher |
| `docker-compose.docker-sock.yaml` | Mounts host `/var/run/docker.sock` into dashboard for compose status + reset APIs |
| `docker-compose.tls.yaml` | PQ TLS on dashboard :8443 + beacon REST via nginx-beacon-pqtls sidecar |
| `docker-compose.hardened.yaml` | Read-only rootfs, cap_drop ALL, no-new-privileges |
| `docker-compose.seccomp.yaml` | Custom seccomp profile (denies ptrace/mount/keyring) |
| `docker-compose.podman.yaml` | Rootless adjustments: strip docker-sock mount, keep uid/gid |
| `docker-compose.rescue.yaml` | Variant override: chainId 32334, rescue image, port shift +100/200 |
| `docker-compose.moscow-chill.yaml` | Variant override: chainId 32335, moscow image, port shift +400 |

## Verify

```sh
until [ "$(docker ps --filter label=com.docker.compose.project=qrl-popup \
                --filter health=healthy --format '{{.Names}}' | wc -l)" -ge 9 ]; do
  sleep 2
done

curl -s -X POST -H 'Content-Type: application/json' \
  --data '{"jsonrpc":"2.0","method":"qrl_blockNumber","params":[],"id":1}' \
  http://127.0.0.1:9545
# expect block ≥ 1 within ~60s of healthy

curl -s http://127.0.0.1:8080/api/validator/summary   # or https://127.0.0.1:8443 under TLS overlay
```

## Gotchas

See `docs/FIRST_RUN.md` for the full list. Key ones:
- `qrl-gqrl:$VARIANT` tag must exist — run `docker tag qrl-popup-gqrl-node1:latest qrl-gqrl:standard` after build.
- `QRL_DATA_DIR` must be set for l2-rescue / l2-moscow or they'll share the qrl-popup bind mount.
- Under the TLS overlay, the dashboard suppresses plain HTTP on :8080 and binds TLS there instead (+ :8443 full-PQ). Opt back in with `QRL_HTTP_ENABLE=1`.
