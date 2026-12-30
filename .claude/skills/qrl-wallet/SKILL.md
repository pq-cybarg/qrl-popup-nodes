---
name: qrl-wallet
description: PQ wallet keystore with three tiers of password handling. Tier 1 server-side Argon2id + ML-DSA-87 keygen (default), tier 2 browser-side Argon2id via WASM, tier 3 Unix socket + OS keychain. All tiers produce identical on-disk keystores (argon2id + AES-256-GCM) at `$HOME/.qrl-dashboard/keystores/<walletId>.json`.
when_to_use: Operator creating a wallet for localnet staking or dev-test tx signing. Unlocking an existing keystore to produce an ML-DSA-87 signature. Listing available wallets. Verifying a wallet's keystore unlocks with a given password.
side_effects: write — creates/reads keystore files under `$HOME/.qrl-dashboard/keystores/`. Mode 0600. No password ever logged. Wallet operations are mTLS-gated when docker-compose.tls.yaml is applied (QRL_TLS_CLIENT_CA set).
inputs:
  - network — zond-private | zond-testnet-local | classic-private (local networks only)
  - password — ≥12 chars
  - walletId — UUID returned by /api/wallet/create
  - messageHex — 0x-prefixed hex for /api/wallet/sign
---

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
