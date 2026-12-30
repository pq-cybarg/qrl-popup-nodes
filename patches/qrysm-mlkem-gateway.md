# theQRL/qrysm: PQ TLS on the gRPC gateway

Companion write-up for `patches/qrysm-mlkem-gateway.patch`.

## What this patch adds

- `--grpc-gateway-cert` + `--grpc-gateway-key` flags on the beacon
  node that make the REST gateway serve HTTPS with TLS 1.3.
- `tls.Config.CurvePreferences = [CurveID(4588) /* X25519MLKEM768 */,
  tls.X25519]` for post-quantum key establishment.
- `--grpc-gateway-client-ca` flag enabling mTLS
  (`tls.RequireAndVerifyClientCert`), so operators can gate
  mutating REST paths to client-cert-signed requests.
- Two matching `Option` constructors: `WithTLS`, `WithClientCA`.

Backwards compatible: when neither cert nor key is set, the gateway
calls `ListenAndServe()` exactly as today.

## Why

The beacon's REST gateway currently speaks plain HTTP. Operators
who want PQ TLS on the REST surface must run an external terminator
(nginx with OpenSSL 3.5's ML-KEM provider is one option; the QRL
popup-node reference deployment ships `nginx-beacon-pqtls` for
exactly this).

Having an external sidecar is fine as a stopgap but adds:
- another process to supervise + rotate certs for
- a plaintext hop over the compose bridge (namespaced, but still)
- version skew between the beacon's own TLS version expectations
  and the sidecar's

Go 1.24's standard library ships X25519MLKEM768 natively via
`tls.CurveID(4588)`. A beacon built against Go 1.24+ needs no
external dependencies to serve PQ TLS — this patch wires it in
with ~50 LoC.

## Testing

Local verification against the popup-node stack:

```sh
# Generate a cert (Ed25519 for browser compat or ML-DSA-87 for
# full-PQ; the gateway doesn't care which).
openssl req -x509 -newkey ed25519 \
    -keyout gw.key -out gw.cert -days 365 -nodes \
    -subj "/CN=beacon-gateway"

# Start the beacon with the new flags.
./beacon-chain \
    --grpc-gateway-port=3600 \
    --grpc-gateway-cert=./gw.cert \
    --grpc-gateway-key=./gw.key \
    --grpc-gateway-client-ca=./qrl-local-ca.cert   # optional mTLS

# Handshake check — look for Negotiated TLS1.3 group: X25519MLKEM768.
openssl s_client -connect localhost:3600 \
    -servername localhost -groups X25519MLKEM768 </dev/null 2>&1 \
    | grep -E 'Peer signature|Negotiated TLS1.3 group'
```

Expected output: `Negotiated TLS1.3 group: X25519MLKEM768`.

## Upstream PR plan

1. Fork `theQRL/qrysm` to a maintainer-facing branch.
2. Apply the patch.
3. Open PR with title: "api/gateway: add TLS + X25519MLKEM768 to
   grpc-gateway" and the body text from this doc.
4. Reference the popup-node reference deployment at
   `pq-cybarg/qrl-popup-nodes` (docs/tls-strategy.md) as the
   consuming operator who's been running the external-nginx
   workaround.

PR submission is operator work — the patch itself is here and
reproducible.

## Adoption path for the popup-node repo

Once this patch is merged + released by qrysm, the popup-node compose
stack can:

1. Drop the `beacon-pqtls` nginx sidecar entirely.
2. Replace its 90-line nginx-beacon-pqtls.conf with two beacon flags.
3. Remove the related container from `docker-compose.tls.yaml`.

Net: -1 container, -90 lines of config, same PQ TLS guarantees.
