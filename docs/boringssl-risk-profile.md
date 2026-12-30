---
title: BoringSSL risk profile — popup-nodes attack surface
nav_order: 20
---

# BoringSSL risk profile for popup-nodes

Catalog of where BoringSSL appears in our stack, which attack
surfaces are affected when a BoringSSL CVE drops, and the generic
mitigations we already apply vs. what an operator would need to
change after a specific advisory.

## Where BoringSSL appears

| Surface | Uses BoringSSL? | Attack surface |
|---|---|---|
| **Dashboard server** (`status-server.js`) listeners on :8080/:8443 | **No** — Node 22's `crypto/tls` links against **OpenSSL 3.5**, not BoringSSL. | N/A on the server side. |
| **nginx-beacon-pqtls** sidecar | **No** — `nginxinc/nginx-unprivileged:alpine` built against **OpenSSL 3.5** (the ML-KEM provider we rely on). | N/A on the sidecar side. |
| **gqrl JSON-RPC** on :9545 | **No** — plain HTTP; no TLS layer. | N/A. |
| **beacon-chain gRPC** on :4100 / REST on :3600 | **No** — Go `crypto/tls` (native, not BoringSSL). | N/A. |
| **Validator-client → beacon** gRPC | **No** — Go `crypto/tls`. | N/A. |
| **Operator's browser** hitting dashboard | **Yes** if Chromium-family (Chrome / Brave / Edge / Opera / Vivaldi / Arc). | Full TLS client surface — cert parsing, handshake, X.509 chain validation, symmetric crypto. |
| **`scripts/chrome-pq.sh`** SPKI pin | **Yes** — relies on Chromium's `--ignore-certificate-errors-spki-list` which goes through BoringSSL. | Pin match uses BoringSSL's SPKI SHA-256 code. |
| **`openssl s_client` tests** | **No** — OpenSSL 3.5. | N/A. |
| **curl in CI** | depends — macOS system curl links **LibreSSL** (BoringSSL-adjacent but distinct), brew curl links **OpenSSL 4.1**. | Tier-1 only if operator CI uses LibreSSL. |
| **gRPC-Go clients** | **No** — Go `crypto/tls` always; gRPC-Go doesn't link BoringSSL. | N/A. |

**Bottom line**: no server-side exposure. Operator-side browser is
the exposure vector.

## Attack scenarios when a BoringSSL CVE drops

### Scenario A: handshake-side RCE / info-leak
(Example class: 2024's `CVE-2024-6387`-style flaws, but in TLS.)

Operator's Chrome handshakes with our dashboard on :8080 or :8443.
If BoringSSL has a parsing flaw, a malicious server could exploit
Chrome through a crafted TLS record. Our dashboard is NOT malicious
— it serves well-formed TLS 1.3 handshakes. Risk is strictly
*transitive* through any other site the operator visits. The
browser-patch path (update Chrome/Brave/Edge) mitigates fully.

**Our action**: nothing on the dashboard side. We don't ship the
browser. `docs/FIRST_RUN.md` already points operators at their
browser's auto-update path.

### Scenario B: cert-chain validation bypass
(Example class: SPKI pin bypass via malformed intermediates.)

The `chrome-pq.sh` SPKI-pin path (`--ignore-certificate-errors-spki-list`)
goes through BoringSSL's `net::HashValue::SHA256` comparison. If a
CVE lets an attacker forge a cert that collides with our SPKI pin
under BoringSSL's comparison, operators could be MitM'd on the
tier-2 (:8443) endpoint.

Mitigation levels:
1. **Operator's Chrome is patched** — the pin check is correct.
2. **Operator's Chrome is unpatched** — tier-2 connection could be
   MitM'd on untrusted networks. But: operators connect to
   **localhost** 127.0.0.1 — the TCP never leaves the host. No
   MitM vector at the network layer; attacker would need local
   process-level access, in which case cert pinning is the least
   of our problems.

**Our action**: tier-2 is advertised as localhost-only in
`docs/tls-strategy.md`; the `ports:` stanza in `docker-compose.tls.yaml`
binds to `127.0.0.1:${QRL_DASHBOARD_PQ_PORT:-8443}:8443` not `0.0.0.0`.
No operator exposure.

### Scenario C: BoringSSL symmetric crypto flaw
(Example class: AES-GCM nonce reuse, ChaCha20-Poly1305 tag forgery.)

Would affect any TLS 1.3 session the operator's Chrome participates
in, including our dashboard. Same localhost-only mitigation applies
— no network attacker can see or inject into a loopback TCP stream.

### Scenario D: QUIC / HTTP/3 side-channel
Our dashboard serves HTTP/1.1 + HTTP/2 only. HTTP/3 is not
negotiated. Chrome's HTTP/3 code path (BoringSSL QUIC) isn't in
scope for us.

## Operator-facing mitigation checklist

If a specific BoringSSL CVE requires immediate action:

1. **Update your browser** — Chrome/Brave/Edge/Opera/Vivaldi/Arc all
   auto-update; force a check: `chrome://settings/help`. Minimum
   fixed version is listed in the advisory.
2. **Verify localhost binding** — `lsof -i :8080 -i :8443` should
   show `127.0.0.1` not `0.0.0.0`.
3. **If the CVE affects cert-validation and you can't update
   immediately**, temporarily drop tier-2 by removing
   `docker-compose.tls.yaml` from your compose up args. Tier-1
   (:8080 Ed25519) still works, and the SPKI-pin bypass is only
   on tier-2.
4. **For long-running operator sessions**, close `chrome-pq.sh`'s
   isolated profile (`--user-data-dir=$HOME/.chrome-qrl-pq`) and
   relaunch after patching — isolated profiles don't auto-update
   with the system Chrome if launched from a specific binary path.

## What we don't need to do

- Patch BoringSSL ourselves — we don't link it.
- Rebuild the dashboard image — Node's OpenSSL isn't affected.
- Rotate server certs — a BoringSSL flaw doesn't compromise cert
  private keys (those are in OpenSSL-land on our side).

## When this doc goes stale

Revisit when:
- A new BoringSSL CVE affects cert-pin comparison or SPKI hash —
  revise Scenario B's localhost-only mitigation if it's shown
  insufficient.
- Our stack starts shipping something that links BoringSSL (e.g.
  if we vendor Chromium per `docs/pq-browser-roadmap.md` path A, we
  take on the server-side risk directly).
