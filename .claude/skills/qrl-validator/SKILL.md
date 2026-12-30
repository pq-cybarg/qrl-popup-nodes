---
name: qrl-validator
description: Beacon REST proxy slice — validator summary, paginated list with sort/filter, proposer+attester duties per epoch, local-keystore enumeration, and a 64-epoch rolling history ring buffer for reward deltas.
when_to_use: Rendering the VALIDATORS or REWARDS tabs. Verifying all validators are active after bring-up. Checking who's supposed to propose in the current epoch. Enumerating keystores under docker/data/dashboard-home/. Pulling per-validator effective-balance history for charting.
side_effects: read-only on all endpoints. Server-side background poller writes to in-memory ring (no persistence). None of these routes are mTLS-gated.
inputs:
  - network — `zond-private` (default), or any configured network with a beacon REST URL.
  - status — optional validator status filter (e.g. `active_ongoing`, `pending_initialized`).
  - epoch — optional; derived from head slot ÷ 32 when omitted.
  - indices — comma-separated validator indices for attester-duty queries.
---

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
