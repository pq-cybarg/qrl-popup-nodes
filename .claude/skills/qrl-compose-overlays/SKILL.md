---
name: qrl-compose-overlays
description: Six composable docker-compose overlays layer on top of the base. Pick a subset to hit the security/TLS/runtime posture you want. Compose merges per-service: last-overlay-wins for scalars, append for lists, merge for maps.
when_to_use: Operator wants a different security posture than the default. Switching from docker to rootless podman. Adding/removing TLS. Debugging whether a flag came from the base or an overlay.
side_effects: none at config-time (compose files are declarative). Takes effect on the next `docker compose up -d`.
inputs: none — overlays are selected by file path on the compose CLI.
---

# qrl-compose-overlays

## Catalog

| File | Adds |
|---|---|
| `docker-compose.yaml` | Base: 4 gqrl, 4 beacon, 1 validator, 1 dashboard, 1 bootstrap-fetcher. Ports on ${QRL_*_PORT_BASE}. |
| `docker-compose.docker-sock.yaml` | Bind-mounts /var/run/docker.sock into dashboard — enables /api/compose/{status,reset,security}, /api/release/{build,load}. |
| `docker-compose.tls.yaml` | PQ TLS on dashboard (dual-serve :8080 Ed25519 + :8443 ML-DSA-87). mTLS gate via QRL_TLS_CLIENT_CA. nginx-beacon-pqtls sidecar on :3643 for beacon REST. |
| `docker-compose.hardened.yaml` | Every service: read_only:true, cap_drop:ALL, no-new-privileges, tmpfs for /tmp + /run. |
| `docker-compose.seccomp.yaml` | Custom seccomp profile applied to every service. Denies ptrace, mount, keyring syscalls. |
| `docker-compose.podman.yaml` | Rootless adjustments: strip docker-sock mount, --userns=keep-id, remove any uid remap. |
| `docker-compose.rescue.yaml` | Variant override: QRL_VARIANT=rescue-edition, chainId 32334, port shift. |
| `docker-compose.moscow-chill.yaml` | Variant override: QRL_VARIANT=moscow-chill, chainId 32335, port shift. |

## Sample compositions

```sh
# Development (fastest bring-up, no security posture).
docker compose -f docker/docker-compose.yaml up -d

# Standard operator posture.
docker compose \
  -f docker/docker-compose.yaml \
  -f docker/docker-compose.docker-sock.yaml \
  -f docker/docker-compose.tls.yaml \
  up -d

# Hardened production posture.
docker compose \
  -f docker/docker-compose.yaml \
  -f docker/docker-compose.docker-sock.yaml \
  -f docker/docker-compose.tls.yaml \
  -f docker/docker-compose.hardened.yaml \
  -f docker/docker-compose.seccomp.yaml \
  up -d

# Rootless podman (no docker-sock).
podman compose \
  -f docker/docker-compose.yaml \
  -f docker/docker-compose.tls.yaml \
  -f docker/docker-compose.hardened.yaml \
  -f docker/docker-compose.seccomp.yaml \
  -f docker/docker-compose.podman.yaml \
  up -d
```

## Merge semantics

Docker compose uses the following merge rules when files are stacked `-f A -f B`:

- Scalars (ports, images, image-tags): B overrides A.
- Sequences (environment: lists, command: arrays): B replaces A unless `!override` is omitted — then they MERGE.
- Maps (environment: dicts, labels): B keys merge into A, B wins on conflicts.

Use `docker compose -f A -f B config` to render the final merged config without bringing up.

## Verify

```sh
docker compose -f docker/docker-compose.yaml -f docker/docker-compose.tls.yaml config | grep -E "image:|ports:" | head -10
```
