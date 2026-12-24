---
title: TLS strategy — PQ, browser trust, mTLS
nav_order: 16
---

# TLS strategy for popup-node operators

> As of RC1 (Dec 2026), no single cert configuration is simultaneously
> (a) CNSA 2.0 compliant, (b) trusted by every shipping browser, and
> (c) post-quantum authenticated. This doc explains what we ship, why
> the gap exists, and how to pick the right tier for your situation.

## The three tiers at a glance

| Tier | Port | Signature | KEX | Browser trust (today) | CNSA 2.0 status |
|---|---|---|---|---|---|
| Browser compat | **:8080** | Ed25519 | X25519MLKEM768 | Green padlock, after root-CA install | **NO** — Ed25519 not CNSA-approved for KEX/sig in 2.0 |
| Full-PQ | **:8443** | ML-DSA-87 | X25519MLKEM768 | Rejected (BoringSSL/NSS/SecureTransport can't validate ML-DSA-87) | **YES** — FIPS 203 + FIPS 204 Level 5 |
| MTC (future) | n/a yet | MTC (ML-DSA-87 tree head) | X25519MLKEM768 | Rejected on stable; Chrome Canary behind `--enable-features=MerkleTreeCerts` | Pending draft-ietf-plants-merkle-tree-certs promotion |

## Why no single-tier answer

- **P-256 is dropped everywhere.** CNSA 2.0 deprecates P-256 for both key exchange and signatures. We deleted it from the `ecdhCurve` list in `status-server.js` and we do not sign any cert with ECDSA-P256.
- **Browsers' TLS libraries are the bottleneck.** `BoringSSL` (Chrome / Brave / Edge), `NSS` (Firefox), and `SecureTransport` (Safari) do not yet validate ML-DSA-87 cert signatures. Installing our root CA in the OS keychain does not change this; the TLS library performs chain validation after key-store lookup. See Chromium issue [40283943](https://issues.chromium.org/40283943), [NSS 3.108 release](https://nss-crypto.org/reference/nss-3.108/) (algorithm available, not yet wired through libsslsrv).
- **SHA-256 is also out.** CNSA 2.0 approves SHA-384, SHA-512, SHA3-{256,384,512}, SHAKE128/256, KMAC128/256. See `docs/cnsa-hash-audit.md` for the sites we still use SHA-256 (Chrome's `--ignore-certificate-errors-spki-list` and macOS `security -Z <sha1>` are external-API-constrained) and the sites we moved to SHA3-384 / SHAKE256 (MTC Merkle tree, release signing).
- **IETF drafts are landing, not landed.** Draft `draft-ietf-tls-mldsa` (TLS 1.3 negotiation for ML-DSA signatures) and `draft-ietf-plants-merkle-tree-certs` (MTC wire format) are both expected to stabilize in 2027; browsers will roll support out through their beta → stable pipelines shortly after.

## Picking a tier

### You want a green padlock in Chrome / Brave / Safari / Firefox today

Use tier 1 (**:8080**).

```sh
scripts/install-qrl-root-ca.sh           # macOS/Linux/Windows auto-detect, one sudo prompt
```

Then open `https://127.0.0.1:8080/`. The cert chain:

```
leaf (Ed25519, CN=localhost)
  ↑ signed by
QRL popup-node local CA (Ed25519, CN=QRL popup-node local CA)   ← installed in your OS trust store
```

- No operator identity leaks — the CA cert's subject is scrubbed (no OS username, no `mkcert` footprint).
- Firefox uses its own NSS DB per-profile. For Firefox trust, run:
  ```sh
  certutil -A -n "QRL popup-node local CA" -t "CT,C,C" \
      -d sql:"$HOME/Library/Application Support/Firefox/Profiles/<profile>" \
      -i docker/tls/qrl-local-ca/root.cert
  ```

### You want full-PQ (ML-DSA-87 + MLKEM) today, in your terminal

Use tier 2 (**:8443**). Openssl 3.5+, Node 22+, Go 1.26 all speak it natively:

```sh
curl -k --cert operator-alice.cert --key operator-alice.key \
    https://127.0.0.1:8443/api/status
openssl s_client -connect 127.0.0.1:8443 -groups X25519MLKEM768
```

### You want to view the full-PQ dashboard in a browser today

Use `scripts/chrome-pq.sh`:

```sh
scripts/chrome-pq.sh                    # auto-detects Chrome/Brave/Edge
scripts/chrome-pq.sh --brave            # force a specific browser
scripts/chrome-pq.sh --list-pin         # print the SPKI pin and exit
```

The launcher pins the ML-DSA-87 cert's SPKI with `--ignore-certificate-errors-spki-list` so Chromium accepts that specific cert — and only that cert — for the duration of the session. An isolated `--user-data-dir` keeps the exemption out of your main profile.

**What the URL bar shows**: Chrome will still mark `https://localhost:8443/` as "Not Secure" because the cert didn't go through standard validation, but the connection works end-to-end. This is the "I'll accept that one cert without validating" bypass, not a trust upgrade.

### You want to be ready when browsers ship MTC

Nothing to do — our `qrl-2.0/tools/qrl-mtc-ca/` already issues MTC batches in the IETF binary wire format (`codec_binary.go`). When Chrome Canary's `--enable-features=MerkleTreeCerts` stabilizes, point it at a batch head URL our CA serves (`qrl-mtc-ca serve ...`).

## mTLS (mutual auth)

Server-side opt-in via `QRL_TLS_CLIENT_CA`. When set, mutating routes (`/api/wallet/*`, `/api/release/*`, `/api/compose/reset`, `/api/compose/down`, `/api/tls/gen-cert`, `/api/zond/reset`) require a client cert signed by the configured CA; read-only routes stay anonymous.

Issue a cert for each operator who needs mutating access:

```sh
scripts/gen-client-cert.sh operator-alice
scripts/gen-client-cert.sh --mldsa87 operator-bob    # full-PQ client cert
```

Output:

```
docker/tls/clients/operator-alice/
  operator-alice.cert    # Ed25519 or ML-DSA-87 leaf, chained to QRL local CA
  operator-alice.key     # private key (chmod 0600)
  operator-alice.p12     # PKCS#12 bundle for OS keychain / browser import
```

Use via `curl`:
```sh
curl --cert docker/tls/clients/operator-alice/operator-alice.cert \
     --key  docker/tls/clients/operator-alice/operator-alice.key \
     -k https://127.0.0.1:8080/api/compose/reset
```

Or import `*.p12` into your browser's OS cert store; the browser prompts to pick a client cert when hitting a protected route. The CN of the presented cert is attached as `req.clientCertSubject` in the server and logged per mutating request.

Override the protected-route list with `QRL_MTLS_REQUIRED_ROUTES=/api/foo,/api/bar` (comma-separated prefixes).

## File layout

```
docker/tls/
├── cert.pem, key.pem                   # active browser-tier cert (sym-copy of ed25519.{cert,key})
├── ed25519.cert, ed25519.key           # Ed25519 leaf, signed by QRL local CA
├── mldsa-tls.cert, mldsa-tls.key       # ML-DSA-87 self-signed (full-PQ tier)
├── qrl-local-ca/
│   ├── root.cert, root.key             # the Ed25519 self-signed root CA
│   └── root.srl                        # openssl serial number tracker
└── clients/
    └── <cn>/<cn>.{cert,key,p12}        # per-operator mTLS client certs
```

## Compliance posture (what we tell auditors)

- **KEX**: X25519MLKEM768 across all tiers. FIPS 203 (ML-KEM) via X25519 hybrid is **CNSA 2.0 aligned** per NSA's 2026 migration guidance.
- **Signatures on wire**:
  - Tier 1 (browser): Ed25519. Not CNSA 2.0; transitional until browsers ship ML-DSA-87.
  - Tier 2 (full-PQ): ML-DSA-87, FIPS 204 Level 5. **CNSA 2.0 compliant**.
  - mTLS: operator-selected per client; default Ed25519, `--mldsa87` emits full-PQ client certs.
- **Hash + MAC**: Operator-configurable (SHA3-384 / SHAKE256 for internal integrity, SHA-384 for KDFs). SHA-256 remains at external pin points we cannot move unilaterally (Chrome SPKI pin API, macOS `security` legacy cert lookup); comments at those call sites document the constraint.
- **No ECDSA-P256, no RSA, no SHA-1 (except the one external-API-forced macOS keychain lookup).**

## When this doc goes stale

Revisit when any of the following happens:
- BoringSSL / NSS / SecureTransport ship ML-DSA-87 TLS cert validation → tier 2 becomes browser-trusted, tier 1 retires.
- `draft-ietf-plants-merkle-tree-certs` promotes beyond draft → wire up `qrl-mtc-ca serve` into the main dashboard flow, add a tier 3 entry.
- Chrome's `--enable-features=MerkleTreeCerts` moves off the trial list → remove `chrome-pq.sh` (no longer needed).
