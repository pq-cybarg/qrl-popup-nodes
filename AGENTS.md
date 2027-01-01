# AGENTS.md

Conventions file consumed by opencode, Aider, Codebuff, Zed AI, Hermes CLI, and other harnesses that honor the AGENTS.md convention.

Each section is a skill — self-contained invocation reference for one subsystem.


## qrl-bring-up

Bring up a popup-node stack via docker compose with the right overlay set. Three stacks ship: qrl-popup (chainId 32333), l2-rescue (32334), l2-moscow (32335). Each selects a combination of overlays — base + docker-sock + tls + hardened + seccomp + podman.

**When to invoke:** After qrl-configure + qrl-build, operator wants a running stack. Switching overlays (e.g. adding hardened + seccomp). Bringing up a sibling L2 stack.

**Side effects:** write — creates docker containers, binds ports (8080/8180/8280 dashboard, 9545/9745/9945 exec, 3600/3700/3800 beacon REST). Reads docker/.env for QRL_VARIANT + port overrides.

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

## qrl-build

Build the four popup-node docker images (gqrl, beacon, validator, dashboard) from source. Variant-aware — gqrl is built against `qrl-2.0/upstream/go-qrl` for standard, or `qrl-2.0/variants/{rescue-edition,moscow-chill}` for the sibling L2s. After building, the gqrl image must be tagged `qrl-gqrl:$QRL_VARIANT` since that's what the compose file references.

**When to invoke:** First-time build after a fresh clone. Source changed in status-server.js / dashboard-v2.html / lib/. Variant source changed under qrl-2.0/variants/. Base image digest refresh. CI reproducibility check.

**Side effects:** write — builds docker images, writes to local docker image store. Non-destructive to chain state.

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

## qrl-chain-reset

DESTRUCTIVE. Wipes chain state across one or all three stacks, regenerates genesis, re-inits gqrl chaindata, brings everything back up. Keystores under docker/data/dashboard-home/ survive. Use when a chain is stuck (fork divergence, "Too deep reorg", Pebble LOCK race) OR after a variant/chainId change.

**When to invoke:** Chain stuck in "Too deep reorg" after a dashboard recreate. Switching variant/chainId mid-chain (genesis hash mismatch). Pebble LOCK persisting across container restarts. Clean slate for a repeatable test.

**Side effects:** DESTRUCTIVE — removes all gqrl + beacon-chain state. Named volumes AND bind-mounted dirs both wiped. Operator keystores under docker/data/dashboard-home/ are preserved.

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

## qrl-compose-overlays

Six composable docker-compose overlays layer on top of the base. Pick a subset to hit the security/TLS/runtime posture you want. Compose merges per-service: last-overlay-wins for scalars, append for lists, merge for maps.

**When to invoke:** Operator wants a different security posture than the default. Switching from docker to rootless podman. Adding/removing TLS. Debugging whether a flag came from the base or an overlay.

**Side effects:** none at config-time (compose files are declarative). Takes effect on the next `docker compose up -d`.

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

## qrl-configure

One-time wizard that generates docker/.env, jwtsecrets, and the per-node bind-mount data dirs for a fresh popup-node clone. Run once before the first `docker compose up`, and again any time you want to switch variant or chainId.

**When to invoke:** Fresh clone of qrl-popup-nodes. Operator needs the .env + jwtsecrets + data dirs created. OR switching between standard / rescue-edition / moscow-chill variants. OR regenerating after a destructive full-reset.

**Side effects:** write — creates docker/.env, docker/data/{config,node[1-4],beacon-node[1-4]}/, docker/data/jwtsecret, docker/data/config/{genesis.json,genesis.ssz,config.yml}. Idempotent against existing chaindata (skips init if chaindata/ exists).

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

## qrl-publish

Sync the publication-eligible subset of the repo to pq-cybarg/qrl-popup-nodes on GitHub. Scrubs identifying strings (OS usernames, maintainer names, pre-RC1 OPSEC-leak genesis alloc). Opsec audit refuses to push on leak. Maintainer-only tool.

**When to invoke:** Shipping a new version to the public remote after local commits land. Dry-run audit before a sensitive release. NOT called by regular operators — this is maintainer scope.

**Side effects:** write — clones pq-cybarg/qrl-popup-nodes to /tmp/qrl-popup-publish-TIMESTAMP, rsyncs a subset, scrubs text files, runs opsec audit, commits + pushes to origin main. Refuses with exit 1 if any pattern in BASE_PATTERNS appears in a text file after scrub.

# qrl-publish

```sh
bash scripts/publish-sync.sh -m "staking + wallet + publish-sync: real on-chain path end to end"
bash scripts/publish-sync.sh --dry-run
QRL_PUBLISH_EXTRA_PATTERNS="my-opsec-string other-pattern" bash scripts/publish-sync.sh -m "..."
```

## Phases

1. **sandbox** — fresh git clone of https://github.com/pq-cybarg/qrl-popup-nodes.git to `/tmp/qrl-popup-publish-<ts>/`
2. **sync** — rsync the publication subset: dashboard-v2.html, status-server.js, docker/, docs/, wiki/, scripts/ (minus publish-sync.sh), patches/, qrl-2.0/{variants,configs,tools}, README.md, CLAUDE.md, LICENSE
3. **scrub** — sed-replace `<operator-name>`/`<maintainer-name>`/`<maintainer-surname>`/`forrest`/`shooster`/`/Users/<operator-name>`/`/Users/forrest`/`<redacted@example.com>` + OPSEC genesis alloc <operator-genesis-alloc> → neutral tokens. Preserves `pq-cybarg` + bare `cybarg`.
4. **audit** — find+grep every text file for BASE_PATTERNS (<operator-name>, <maintainer-name>, <maintainer-surname>, forrest, shooster, /Users/<operator-name>, /Users/forrest, <scrubbed-genesis>) + any QRL_PUBLISH_EXTRA_PATTERNS. Exit 1 on hit.
5. **commit** — author pinned to `pq-cybarg <resistant@tuta.com>`, GPG off.
6. **push** — git push origin main.

## Audit robustness

`set +e +o pipefail` locally scoped around the audit loop — grep's exit 1 on no-match doesn't short-circuit the whole script (previously manifested as exit 144 with only "scrubbing..." in output). git commit output is captured instead of piped so failures are logged.

## Verify

```sh
# Dry-run proves the scrub audit + patch content without pushing.
bash scripts/publish-sync.sh --dry-run -m "test"
# Expect: [publish] opsec audit: CLEAN ✓ then exit 0 without a push.

# Post-publish verify.
gh api repos/pq-cybarg/qrl-popup-nodes/commits --jq '.[0].sha + " " + .[0].commit.message' | head -1
```

## qrl-release-signing

Build + sign + verify docker-image releases with ML-DSA-87 (FIPS 204 Level 5). Produces two signed manifests — SHA3-384SUMS.txt (primary, CNSA 2.0 approved) and SHA256SUMS.txt (legacy for pre-RC1 consumers). Each manifest independently signed by the same ML-DSA-87 key.

**When to invoke:** Producing a tagged release of popup-node images. Verifying a received release before `docker load`. Auditing CNSA 2.0 hash compliance. Checking release authenticity against a pinned public key.

**Side effects:** write — build-images.sh writes `.oci.tar` to docker/out/. sign-images.sh writes SHA3-384SUMS.txt + SHA3-384SUMS.txt.qrlsig + SHA256SUMS.txt + SHA256SUMS.txt.qrlsig. verify-images.sh is read-only.

# qrl-release-signing

## Build

```sh
./docker/build-images.sh                 # all 4 images → docker/out/*.oci.tar
./docker/build-images.sh dashboard       # single image
```

## Sign

```sh
SEED_HEX=$(python3 -c "import secrets; print(secrets.token_hex(48))") \
  ./docker/sign-images.sh

# outputs:
#   docker/out/SHA3-384SUMS.txt          primary manifest (CNSA 2.0, FIPS 202)
#   docker/out/SHA3-384SUMS.txt.qrlsig   ML-DSA-87 signature over SHA3-384(SHA3-384SUMS.txt)
#   docker/out/SHA256SUMS.txt            legacy manifest (pre-RC1 compat)
#   docker/out/SHA256SUMS.txt.qrlsig     legacy signature
```

## Verify

```sh
./docker/verify-images.sh
# prefers SHA3-384 manifest, falls back to SHA-256 with a warning if primary missing.
# Two-step check:
#   1. ML-DSA-87 signature valid against the signer's declared pubkey
#   2. Every listed tarball's hash matches
# Operator MUST cross-reference the printed signer pubkey against a pinned trusted key
# (published elsewhere) — else you're trusting the .qrlsig file at face value.
```

## CNSA 2.0 compliance

| Hash | Use | CNSA 2.0 |
|---|---|---|
| SHA3-384 | primary release manifest | ✓ approved (FIPS 202) |
| SHA-384 | optional sidecar for toolchains without SHA3 | ✓ approved (FIPS 180-4) |
| SHA-256 | legacy pre-RC1 compat only | ✗ NOT on approval list |

External-API-forced SHA-256 / SHA-1 sites (Chrome SPKI pin, macOS keychain lookup) are annotated in-source and tracked in `docs/cnsa-hash-audit.md`.

## Verify (end-to-end)

```sh
SEED_HEX=$(python3 -c "import secrets; print(secrets.token_hex(48))") bash docker/sign-images.sh
bash docker/verify-images.sh
# expect: "signature valid", "all listed tarballs match their pinned SHA3-384", "release VERIFIED"
```

## qrl-snapshots

Compose-aware chain-snapshot tool. Pauses the stack, snapshots all bind-mounted chain state + named volumes into a single tarball under docker/snapshots/, un-pauses. Supports save, restore, list, delete, and fork (clone a snapshot into a new variant's data dir).

**When to invoke:** Before a destructive experiment (variant swap, chain reset). Preserving a known-good state before an upgrade. Cloning a producing chain into another variant's bind-mount for comparison. Rolling back a bad reset.

**Side effects:** write — pauses compose project, reads data/ + named volumes, writes tarball + JSON metadata. Restore overwrites data/ + named volumes. Fork writes to the destination variant's data dir.

# qrl-snapshots

```sh
# Save
bash docker/chain-snapshot.sh save pre-hardfork-2026-12 --note "before chainId bump"

# List
bash docker/chain-snapshot.sh list
bash docker/chain-snapshot.sh list --json          # JSON for /api/snapshots

# Restore (destructive)
bash docker/chain-snapshot.sh restore pre-hardfork-2026-12

# Delete
bash docker/chain-snapshot.sh delete pre-hardfork-2026-12

# Fork — clone qrl-popup state into l2-rescue data dir with a new variant marker
bash docker/chain-snapshot.sh fork --src pre-hardfork-2026-12 \
  --new-name rescue-divergence --to-variant rescue-edition
```

## Server endpoints

Dashboard calls these same operations via HTTP:

```
GET  /api/snapshots                              → array of {name, note, variant, chainId, createdAt, sizeBytes}
POST /api/snapshots/save      {name, note?}      → {success, path}
POST /api/snapshots/restore   {name}             → {success}
POST /api/snapshots/delete    {name}             → {success}
POST /api/snapshots/fork      {src, newName, toVariant, note?}
```

## Layout

```
docker/snapshots/
├── <name>.tar.zst              # zstd-compressed tarball
└── <name>.json                 # { name, variant, chainId, createdAt, note, sizeBytes, checksumSHA3-384 }
```

## Verify

```sh
bash docker/chain-snapshot.sh list
# Lists all snapshots with timestamp + size + variant.
```

## qrl-staking

Non-custodial deposit flow for new validators and voluntary-exit submission. The dashboard produces ABI-encoded calldata for the deposit contract's `deposit(bytes,bytes,bytes,bytes,bytes32)` — operator signs the raw tx locally with their funding wallet and submits the signed hex back through the proxy.

**When to invoke:** Operator has a validator keypair (pubkey + withdrawal_credentials + DepositData signature + deposit_data_root) and wants to submit a new validator deposit. Operator wants to voluntary-exit an existing validator.

**Side effects:** write — build-deposit-call is read-only (pure calldata generation). submit-signed-deposit forwards to execution-layer qrl_sendRawTransaction and may create an on-chain tx. mTLS gated under `/api/staking/` prefix.

# qrl-staking

Two-endpoint flow:

## 1. Build the calldata

```
POST /api/staking/build-deposit-call
{
  "pubkey":                "0x…(5184 hex)",
  "withdrawalCredentials": "0x02…(62 hex)",
  "randaoCommitment":      "0x…(64 hex)",
  "signature":             "0x…(9190 hex)",
  "depositDataRoot":       "0x…(64 hex)",
  "amountQrlGwei":         "2000000000000"
}

→ {
  "success": true,
  "to":       "Q4242424242…4242",   // deposit contract (from genesis template)
  "value":    "0x1d1a94a2000",       // amountQrlGwei in hex
  "selector": "0xc1da06e2",          // keccak-256 prefix of deposit(bytes,bytes,bytes,bytes,bytes32)
  "calldata": "0xc1da06e2…(ABI-encoded)"
}
```

## 2. Operator signs + submits

Operator takes the `{to, value, calldata}` payload, signs an EIP-1559 tx locally with their funding wallet (via `qrl-wallet-cli` or the dashboard's `/api/wallet/sign` for the raw-tx bytes), then:

```
POST /api/staking/submit-signed-deposit
{ "rawTx": "0x02f8…(signed)" }

→ { "success": true, "txHash": "0x…" }
```

## Voluntary exit (SSZ, not Ethereum tx)

Exits aren't contract calls. Operator produces a `SignedVoluntaryExit` SSZ blob via the validator-key owner's wallet, then POSTs it to the beacon's `/qrl/v1/beacon/pool/voluntary_exits` endpoint directly. The dashboard surfaces the curl invocation; it does NOT custody the validator key.

## Why non-custodial

Validator signing keys must stay with the operator. The dashboard does mechanical work (ABI encoding + RPC proxy) only. Full key-custodial signing would require wiring in `qrl-wallet-cli stake-deposit` as a trusted child process — tracked under upstream wallet-cli work, not dashboard scope.

## Verify

```sh
# Anonymous POST → 401 mTLS gate.
curl -sk -o /dev/null -w "%{http_code}\n" -X POST https://127.0.0.1:8443/api/staking/build-deposit-call
# expect 401
```

## qrl-tls

Three-tier TLS strategy for popup-node control planes. Browser tier (:8080 Ed25519 + X25519MLKEM768), full-PQ tier (:8443 ML-DSA-87 + X25519MLKEM768), optional MTC tier (future). Includes local CA setup, mTLS client cert issuance, Chrome SPKI-pin launcher.

**When to invoke:** Operator wants a green padlock in Chrome/Brave/Safari/Firefox for the dashboard. Wants full post-quantum handshake (openssl 3.5+ client). Needs client-cert-gated mutating API calls. Issuing operator certs. Rotating the local CA.

**Side effects:** write — creates docker/tls/{cert.pem,key.pem,ed25519.{cert,key},mldsa-tls.{cert,key},qrl-local-ca/root.{cert,key},clients/<cn>/*.{cert,key,p12}}. install-qrl-root-ca.sh writes to /Library/Keychains/System.keychain (macOS, needs sudo) or /usr/local/share/ca-certificates/ (Debian/Ubuntu via sudo).

# qrl-tls

## Three tiers

| Tier | Port | Signature | KEX | Browser trust | CNSA 2.0 |
|---|---|---|---|---|---|
| Browser compat | :8080 | Ed25519 | X25519MLKEM768 | Green padlock after `install-qrl-root-ca.sh` | NO (Ed25519) |
| Full-PQ | :8443 | ML-DSA-87 | X25519MLKEM768 | Rejected by stable browsers | YES (FIPS 203 + 204 L5) |
| MTC (future) | n/a yet | MTC tree | X25519MLKEM768 | Chrome Canary flag only | Pending IETF draft |

## Setup commands

```sh
# 1. Generate local CA + leaf certs (one-time per operator host).
bash docker/gen-tls-cert.sh

# 2. Install local CA to OS trust store for browser green padlock.
scripts/install-qrl-root-ca.sh
#   macOS:   security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain
#   Linux:   update-ca-certificates (Debian) / update-ca-trust (Fedora) / trust extract-compat (Arch)
#   Windows: certutil -addstore -f Root

# 3. Issue operator mTLS client cert.
scripts/gen-client-cert.sh operator-alice           # Ed25519 (default)
scripts/gen-client-cert.sh --mldsa87 operator-bob   # full-PQ client cert
scripts/gen-client-cert.sh --list                   # enumerate issued certs

# 4. Chrome/Brave/Edge launcher that pins the ML-DSA-87 cert SPKI
#    (bypasses BoringSSL's ML-DSA-87 rejection for exactly that cert).
scripts/chrome-pq.sh
scripts/chrome-pq.sh --brave               # force Brave
scripts/chrome-pq.sh --list-pin            # print SPKI pin
```

## mTLS enforcement

`docker-compose.tls.yaml` sets `QRL_TLS_CLIENT_CA=/opt/qrl/tls/qrl-local-ca/root.cert`. Per-route middleware in `status-server.js` gates these prefixes to mTLS:

```
/api/wallet/, /api/release/, /api/compose/reset, /api/compose/down,
/api/tls/gen-cert, /api/zond/reset, /api/staking/
```

Override via env: `QRL_MTLS_REQUIRED_ROUTES=/api/foo,/api/bar`.

Anonymous GETs to non-gated paths still work. Mutating calls without a valid client cert return `401 { "error": "client certificate required", "tlsAuthorizationError": "UNABLE_TO_GET_ISSUER_CERT_LOCALLY" }`.

## Verify

```sh
# :8080 handshake — Ed25519 + MLKEM
echo | openssl s_client -connect 127.0.0.1:8080 -servername localhost \
  -groups X25519MLKEM768 2>&1 | grep -E "Peer signature|Negotiated TLS1.3 group"

# :8443 full-PQ handshake — ML-DSA-87 + MLKEM
echo | openssl s_client -connect 127.0.0.1:8443 -servername localhost \
  -groups X25519MLKEM768 2>&1 | grep -E "Peer signature|Negotiated TLS1.3 group"

# mTLS gate (anonymous → 401)
curl -sk -o /dev/null -w "%{http_code}\n" -X POST https://127.0.0.1:8443/api/compose/reset
#   expect 401
```

See `docs/tls-strategy.md` for the full three-tier explanation and `docs/cnsa-hash-audit.md` for the hash/MAC compliance scorecard.

## qrl-validator

Beacon REST proxy slice — validator summary, paginated list with sort/filter, proposer+attester duties per epoch, local-keystore enumeration, and a 64-epoch rolling history ring buffer for reward deltas.

**When to invoke:** Rendering the VALIDATORS or REWARDS tabs. Verifying all validators are active after bring-up. Checking who's supposed to propose in the current epoch. Enumerating keystores under docker/data/dashboard-home/. Pulling per-validator effective-balance history for charting.

**Side effects:** read-only on all endpoints. Server-side background poller writes to in-memory ring (no persistence). None of these routes are mTLS-gated.

# qrl-validator

Endpoints under `/api/validator/*` — all proxy to the beacon's `/qrl/v1/*` REST surface at (default) http://beacon-node1:3600.

| Route | Proxies | Returns |
|---|---|---|
| `GET /api/validator/summary` | /node/syncing + /beacon/headers/head + /finality_checkpoints + /states/head/validators | `{headSlot, isSyncing, finality:{currentJustified,previousJustified,finalized}, validators:{total,active,byStatus,totalBalanceGwei,effectiveBalanceGwei}}` |
| `GET /api/validator/list?status=&limit=&offset=` | /beacon/states/head/validators | paginated `[{index,status,balanceGwei,effectiveBalanceGwei,pubkey,withdrawalCredentials,...}]` |
| `GET /api/validator/duties?epoch=&indices=` | /validator/duties/proposer/{epoch} + /validator/duties/attester/{epoch} | `{proposer:[{slot,validator_index,pubkey}], attester:[{slot,validator_index,committee_index,...}]}` |
| `GET /api/validator/local-keystores` | reads docker/data/dashboard-home/ | `[{pubkey, path}]` (NO private material) |
| `GET /api/validator/history?index=&epochs=` | server-side ring (poll every 60s) | `{epochs:[{epoch,slot,timestamp,balanceGwei,effectiveBalanceGwei,status}], cap:64, pollIntervalMs:60000}` |

## History cache

Polls `/qrl/v1/beacon/states/head/validators` every 60s, dedups on same-epoch, keeps last 64 snapshots per network. Boots at server start via `startValidatorHistoryPoller()`. Cache is in-memory; wipes on dashboard restart.

## Verify

```sh
curl -s http://127.0.0.1:8180/api/validator/summary | python3 -m json.tool | head -20
# active=4/4, finalized.epoch advancing
```

## qrl-variants

Three variant trees share the dashboard + beacon but ship different gqrl execution clients with distinct precompile sets. standard (chainId 32333, QIP #46 canonical), rescue-edition (32334, adds 0x20 Rescue-Prime + 0x21 STARK verifier + 0x1f mldsa87-with-addr), moscow-chill (32335, keccak-512 block hash + alt consensus).

**When to invoke:** Operator wants to switch what the primary stack runs. Comparing precompile behavior across variants. Testing a variant's new opcode or gas schedule. Cloning producing state from one variant to another via snapshot fork.

**Side effects:** write — rebuilds gqrl image for the variant, retags, recreates gqrl containers. Does NOT touch chain state unless followed by full-reset. Variant switch mid-chain will fail with "database contains incompatible genesis".

# qrl-variants

## Trees

| Variant | chainId | Source | Unique precompiles |
|---|---|---|---|
| standard | 32333 | qrl-2.0/upstream/go-qrl | 0x03 ML-DSA-87 verify, 0x06 SHAKE256 (QIP #46 canonical) |
| rescue-edition | 32334 | qrl-2.0/variants/rescue-edition | + 0x20 Rescue-Prime hash, 0x21 STARK verifier, 0x1f ML-DSA-87 verify-with-addr |
| moscow-chill | 32335 | qrl-2.0/variants/moscow-chill | keccak-512 block hash + alt consensus timing |

## Build + tag per variant

```sh
for V in standard rescue-edition moscow-chill; do
  case $V in
    standard)        PATH_ARG=qrl-2.0/upstream/go-qrl ;;
    rescue-edition)  PATH_ARG=qrl-2.0/variants/rescue-edition ;;
    moscow-chill)    PATH_ARG=qrl-2.0/variants/moscow-chill ;;
  esac
  docker build --build-arg QRL_VARIANT_PATH=$PATH_ARG \
    -f docker/popup-node/Dockerfile.gqrl -t qrl-gqrl:$V .
done
```

## Switch the primary stack's variant

```sh
# 1. Full reset qrl-popup (destructive — see qrl-chain-reset).
scripts/full-reset.sh qrl-popup

# 2. Edit docker/.env — set QRL_VARIANT=rescue-edition + QRL_CHAIN_ID=32334.

# 3. Re-run configure.sh so genesis + chaindata match the new variant.
bash docker/configure.sh

# 4. Bring up.
docker compose -f docker/docker-compose.yaml ... up -d
```

## Side-by-side variants

Each variant gets its own compose project (-p) + data dir. See `qrl-bring-up` for l2-rescue and l2-moscow bring-up.

## Variant-source audit

```sh
diff -ruN qrl-2.0/upstream/go-qrl/core/vm/contracts.go \
          qrl-2.0/variants/rescue-edition/core/vm/contracts.go | head -40
# Shows the precompile-table divergence.
```

See `docs/rc1-relay/audit-overlap.md` for the full upstream↔variant divergence catalog.

## Verify

```sh
for p in 9545 9745 9945; do
  curl -s -X POST -H 'Content-Type: application/json' \
    --data '{"jsonrpc":"2.0","method":"qrl_chainId","params":[],"id":1}' \
    http://127.0.0.1:$p | python3 -c 'import sys,json; print(int(json.load(sys.stdin)["result"],16))'
done
# expect: 32333, 32334, 32335
```

## qrl-wallet

PQ wallet keystore with three tiers of password handling. Tier 1 server-side Argon2id + ML-DSA-87 keygen (default), tier 2 browser-side Argon2id via WASM, tier 3 Unix socket + OS keychain. All tiers produce identical on-disk keystores (argon2id + AES-256-GCM) at `$HOME/.qrl-dashboard/keystores/<walletId>.json`.

**When to invoke:** Operator creating a wallet for localnet staking or dev-test tx signing. Unlocking an existing keystore to produce an ML-DSA-87 signature. Listing available wallets. Verifying a wallet's keystore unlocks with a given password.

**Side effects:** write — creates/reads keystore files under `$HOME/.qrl-dashboard/keystores/`. Mode 0600. No password ever logged. Wallet operations are mTLS-gated when docker-compose.tls.yaml is applied (QRL_TLS_CLIENT_CA set).

# qrl-wallet

Server endpoints (all under mTLS gate when TLS overlay is active):

| Route | Tier | Shape |
|---|---|---|
| `POST /api/wallet/create` | 1 | `{network, password, confirmPassword}` → `{walletId, address, publicKey}` |
| `POST /api/wallet/create/prepare` | 2 | `{network}` → `{sessionId, salt, argon2Params}` |
| `POST /api/wallet/create/seal` | 2 | `{sessionId, kekHex}` → `{walletId, address, publicKey}` |
| `POST /api/wallet/unlock` | 1 | `{walletId, password}` → `{success, address}` |
| `POST /api/wallet/sign` | 1 | `{walletId, password, messageHex}` → `{signature, publicKey}` |
| `POST /api/wallet/verify` | 3c | `{walletId, kekHex}` — tier-3 keychain-unlock check (NOT sig verify) |
| `GET /api/wallet/list` | — | `{wallets: [{walletId, address, network}]}` |

## Tier 1 example (via mTLS over :8443)

```python
import ssl, json, urllib.request
ctx = ssl.create_default_context(); ctx.check_hostname=False; ctx.verify_mode=ssl.CERT_NONE
ctx.load_cert_chain('docker/tls/clients/operator-alice/operator-alice.cert',
                    'docker/tls/clients/operator-alice/operator-alice.key')
def req(path, body):
    r = urllib.request.Request('https://127.0.0.1:8443' + path, method='POST',
        data=json.dumps(body).encode(), headers={'Content-Type':'application/json'})
    return json.loads(urllib.request.urlopen(r, context=ctx, timeout=120).read())

PW = 'operator-test-pw-1234'
d = req('/api/wallet/create', {'network':'zond-private','password':PW,'confirmPassword':PW})
WID, PK = d['walletId'], d['publicKey']

sig = req('/api/wallet/sign', {'walletId':WID,'password':PW,'messageHex':'deadbeef'*8})['signature']
# Externally verify via mldsa87keygen
# docker exec qrl-dashboard /opt/qrl/bin/mldsa87keygen -verify -pubkey $PK -message deadbeef... -signature $sig
```

## Keygen tool

Container builds `mldsa87keygen` into `/opt/qrl/bin/mldsa87keygen` (from `qrl-2.0/tools/mldsa87keygen`). Exposed to lib/keygen.js + lib/sign.js via `QRL_MLDSA_BIN` env.

## Argon2id

Node 22 doesn't have `crypto.argon2Sync`. `lib/keystore.js` falls back to shelling out to `openssl kdf -algorithm ARGON2ID` (OpenSSL 3.5+ supports it natively).

## Verify

```sh
python3 -c "
import ssl, urllib.request, json
ctx = ssl.create_default_context(); ctx.check_hostname=False; ctx.verify_mode=ssl.CERT_NONE
ctx.load_cert_chain('docker/tls/clients/operator-alice/operator-alice.cert',
                    'docker/tls/clients/operator-alice/operator-alice.key')
d = json.loads(urllib.request.urlopen('https://127.0.0.1:8443/api/wallet/list', context=ctx, timeout=5).read())
print(f'{len(d[\"wallets\"])} wallet(s)')"
```
