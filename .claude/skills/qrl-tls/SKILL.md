---
name: qrl-tls
description: Three-tier TLS strategy for popup-node control planes. Browser tier (:8080 Ed25519 + X25519MLKEM768), full-PQ tier (:8443 ML-DSA-87 + X25519MLKEM768), optional MTC tier (future). Includes local CA setup, mTLS client cert issuance, Chrome SPKI-pin launcher.
when_to_use: Operator wants a green padlock in Chrome/Brave/Safari/Firefox for the dashboard. Wants full post-quantum handshake (openssl 3.5+ client). Needs client-cert-gated mutating API calls. Issuing operator certs. Rotating the local CA.
side_effects: write — creates docker/tls/{cert.pem,key.pem,ed25519.{cert,key},mldsa-tls.{cert,key},qrl-local-ca/root.{cert,key},clients/<cn>/*.{cert,key,p12}}. install-qrl-root-ca.sh writes to /Library/Keychains/System.keychain (macOS, needs sudo) or /usr/local/share/ca-certificates/ (Debian/Ubuntu via sudo).
inputs:
  - `--mldsa87` flag to gen-client-cert.sh — issue ML-DSA-87 (full-PQ) client cert instead of Ed25519.
  - cert CN — identifies operator (shows up in logs when mTLS auth succeeds).
---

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
