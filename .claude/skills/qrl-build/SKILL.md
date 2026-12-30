---
name: qrl-build
description: Build the four popup-node docker images (gqrl, beacon, validator, dashboard) from source. Variant-aware — gqrl is built against `qrl-2.0/upstream/go-qrl` for standard, or `qrl-2.0/variants/{rescue-edition,moscow-chill}` for the sibling L2s. After building, the gqrl image must be tagged `qrl-gqrl:$QRL_VARIANT` since that's what the compose file references.
when_to_use: First-time build after a fresh clone. Source changed in status-server.js / dashboard-v2.html / lib/. Variant source changed under qrl-2.0/variants/. Base image digest refresh. CI reproducibility check.
side_effects: write — builds docker images, writes to local docker image store. Non-destructive to chain state.
inputs:
  - QRL_VARIANT_PATH (build-arg) — one of `qrl-2.0/upstream/go-qrl`, `qrl-2.0/variants/rescue-edition`, `qrl-2.0/variants/moscow-chill`. Required for `qrl-gqrl:*` tags; other images don't take it.
---

# qrl-build

```sh
# Build all 4 images at default (standard) variant.
docker compose -f docker/docker-compose.yaml build

# Build gqrl explicitly per variant.
docker build -f docker/popup-node/Dockerfile.gqrl \
  --build-arg QRL_VARIANT_PATH=qrl-2.0/upstream/go-qrl \
  -t qrl-gqrl:standard .

docker build -f docker/popup-node/Dockerfile.gqrl \
  --build-arg QRL_VARIANT_PATH=qrl-2.0/variants/rescue-edition \
  -t qrl-gqrl:rescue-edition .

docker build -f docker/popup-node/Dockerfile.gqrl \
  --build-arg QRL_VARIANT_PATH=qrl-2.0/variants/moscow-chill \
  -t qrl-gqrl:moscow-chill .
```

## Four Dockerfiles

| File | Builds | Base |
|---|---|---|
| `docker/popup-node/Dockerfile.gqrl` | gqrl execution client | `golang:1.26.5-alpine` (builder) → `alpine:3.22` (runtime) |
| `docker/popup-node/Dockerfile.beacon` | qrysm beacon-chain | `golang:1.26.5-alpine` → `alpine:3.22` |
| `docker/popup-node/Dockerfile.validator` | qrysm validator | `golang:1.26.5-alpine` → `alpine:3.22` |
| `docker/popup-node/Dockerfile.status-server` | dashboard (Node 22 + mldsa87keygen builder stage) | `node:22-alpine` + `golang:1.26.5-alpine` → `node:22-alpine` |

## The retag step

After `docker compose build`, images land as `<project>-<service>:latest` (e.g. `qrl-popup-gqrl-node1:latest`). But `docker-compose.yaml` references `qrl-gqrl:${QRL_VARIANT:-standard}`. Tag manually:

```sh
docker tag qrl-popup-gqrl-node1:latest qrl-gqrl:standard
# ...or whichever variant you built.
```

For sibling-stack dashboards (l2-rescue, l2-moscow), tag the dashboard image too:

```sh
docker tag qrl-popup-dashboard:latest l2-rescue-dashboard:latest
docker tag qrl-popup-dashboard:latest l2-moscow-dashboard:latest
```

## Verify

```sh
docker images qrl-gqrl --format '{{.Repository}}:{{.Tag}}  {{.CreatedSince}}'
# qrl-gqrl:standard        <N> ago
# qrl-gqrl:rescue-edition  <N> ago
# qrl-gqrl:moscow-chill    <N> ago
```
