---
name: qrl-snapshots
description: Compose-aware chain-snapshot tool. Pauses the stack, snapshots all bind-mounted chain state + named volumes into a single tarball under docker/snapshots/, un-pauses. Supports save, restore, list, delete, and fork (clone a snapshot into a new variant's data dir).
when_to_use: Before a destructive experiment (variant swap, chain reset). Preserving a known-good state before an upgrade. Cloning a producing chain into another variant's bind-mount for comparison. Rolling back a bad reset.
side_effects: write — pauses compose project, reads data/ + named volumes, writes tarball + JSON metadata. Restore overwrites data/ + named volumes. Fork writes to the destination variant's data dir.
inputs:
  - name — snapshot name (freeform; becomes filename)
  - note — optional description recorded in the metadata JSON
  - src — snapshot name for restore/fork
  - newName — destination name for fork
  - toVariant — destination variant (standard / rescue-edition / moscow-chill) for fork
---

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
