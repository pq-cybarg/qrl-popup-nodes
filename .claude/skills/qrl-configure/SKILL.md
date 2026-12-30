---
name: qrl-configure
description: One-time wizard that generates docker/.env, jwtsecrets, and the per-node bind-mount data dirs for a fresh popup-node clone. Run once before the first `docker compose up`, and again any time you want to switch variant or chainId.
when_to_use: Fresh clone of qrl-popup-nodes. Operator needs the .env + jwtsecrets + data dirs created. OR switching between standard / rescue-edition / moscow-chill variants. OR regenerating after a destructive full-reset.
side_effects: write — creates docker/.env, docker/data/{config,node[1-4],beacon-node[1-4]}/, docker/data/jwtsecret, docker/data/config/{genesis.json,genesis.ssz,config.yml}. Idempotent against existing chaindata (skips init if chaindata/ exists).
inputs:
  - QRL_VARIANT (optional) — one of `standard`, `rescue-edition`, `moscow-chill`. Default `standard`.
  - QRL_CHAIN_ID (optional) — must match the variant's genesis template (32333/32334/32335).
  - QRL_DATA_DIR (optional) — bind-mount target. Default `./data`. Set `./data-l2-rescue` or `./data-l2-moscow` for isolated variant stacks.
---

# qrl-configure

```sh
bash docker/configure.sh
```

Interactive wizard. Produces everything the compose stack needs on a fresh clone. Writes:

- `docker/.env` with `QRL_VARIANT`, `QRL_CHAIN_ID`, per-service port bases, JWT secret references.
- `docker/data/config/genesis.json` + `genesis.ssz` from `qrl-2.0/configs/localnet/genesis-template.json` with placeholders expanded.
- `docker/data/config/config.yml` — beacon-chain phase0/altair/bellatrix fork epochs.
- `docker/data/config/jwtsecret-node{1,2,3,4}` — four 32-byte secrets.
- `docker/data/{node,beacon-node}[1-4]/` — bind-mount targets.
- `docker/data/node[1-4]/gqrl/` — initialised with `gqrl init genesis.json` (via a one-shot `docker run` on `qrl-gqrl:$QRL_VARIANT`).

## Gotchas

1. `gqrl init` is skipped if `chaindata/` already exists. To re-init: `rm -rf docker/data/node*/gqrl/gqrl` before running.
2. The `qrl-gqrl:$QRL_VARIANT` tag must exist — either from a prior `docker compose build` or `docker tag`. See `qrl-build`.
3. For sibling variants (l2-rescue, l2-moscow) set `QRL_DATA_DIR=./data-l2-rescue` + `QRL_CHAIN_ID=32334` (or `-moscow` + `32335`) and re-run the wizard.

## Expected output (tail)

```
[configure] gqrl chaindata initialized for 4 node(s)
[configure] configuration complete
```

## Verify

```sh
ls docker/data/config/        # genesis.json, genesis.ssz, config.yml, jwtsecret-node{1..4}
test -s docker/.env && echo "env ok"
```
