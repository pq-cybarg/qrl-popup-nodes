---
applyTo: "qrl-2.0/variants/**,docker/docker-compose.rescue.yaml,docker/docker-compose.moscow-chill.yaml"
---

# qrl-variants

Three variant trees share the dashboard + beacon but ship different gqrl execution clients with distinct precompile sets. standard (chainId 32333, QIP #46 canonical), rescue-edition (32334, adds 0x20 Rescue-Prime + 0x21 STARK verifier + 0x1f mldsa87-with-addr), moscow-chill (32335, keccak-512 block hash + alt consensus).

**When:** Operator wants to switch what the primary stack runs. Comparing precompile behavior across variants. Testing a variant's new opcode or gas schedule. Cloning producing state from one variant to another via snapshot fork.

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
