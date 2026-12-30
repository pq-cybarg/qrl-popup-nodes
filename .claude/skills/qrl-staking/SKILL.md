---
name: qrl-staking
description: Non-custodial deposit flow for new validators and voluntary-exit submission. The dashboard produces ABI-encoded calldata for the deposit contract's `deposit(bytes,bytes,bytes,bytes,bytes32)` — operator signs the raw tx locally with their funding wallet and submits the signed hex back through the proxy.
when_to_use: Operator has a validator keypair (pubkey + withdrawal_credentials + DepositData signature + deposit_data_root) and wants to submit a new validator deposit. Operator wants to voluntary-exit an existing validator.
side_effects: write — build-deposit-call is read-only (pure calldata generation). submit-signed-deposit forwards to execution-layer qrl_sendRawTransaction and may create an on-chain tx. mTLS gated under `/api/staking/` prefix.
inputs:
  - pubkey — 0x + 5184 hex (ML-DSA-87 validator pubkey, 2592 bytes)
  - withdrawalCredentials — 0x02-prefix + 62 hex (QRL-style withdrawal creds)
  - randaoCommitment — 0x + 64 hex (bytes32)
  - signature — 0x + 9190 hex (ML-DSA-87 DepositData signature)
  - depositDataRoot — 0x + 64 hex (SSZ hash tree root of DepositData)
  - amountQrlGwei — string decimal, min `2000000000000` (= 2000 QRL)
  - rawTx — 0x-prefixed hex of the operator-signed EIP-1559 tx targeting the deposit contract
---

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
