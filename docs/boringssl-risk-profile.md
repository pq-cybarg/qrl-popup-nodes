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

## Known CVEs — exposure assessment

### CVE-2026-114015 — improper TLS cert validation in Apple's BoringSSL integration
**Date**: patched by Apple 2026-12-21 across iOS / iPadOS / macOS / watchOS / tvOS / HomePod / HomeView (OS 27.3 and older-release-branch backports).
**Class**: privileged-network-position MitM. Invalid certificates get accepted, bypassing a core chain-validation check.
**CVSS v3.1**: 8.1 (High). EPSS 1.5%. No confirmed ITW exploitation as of early Jan 2027 but public PoCs exist.
**Affected**: Safari + WebKit on Apple OSes pre-27.3; also every Apple framework that links the same BoringSSL build.

**Popup-nodes exposure**:
- **Safari on macOS hitting the dashboard**: potentially affected if the operator is on a pre-27.3 macOS AND the dashboard is reachable over a network an attacker controls. We bind `127.0.0.1:8080/8443` in `docker-compose.tls.yaml` — the TCP stream never leaves the host — so no network attacker can inject a forged cert into the handshake. **Not exposed via our configuration.**
- **Operator's other Safari browsing**: patch Safari (System Settings → General → Software Update).

**Mitigation**:
1. `scripts/install-qrl-root-ca.sh --check` to confirm `127.0.0.1` binding is still in place on your compose stack.
2. Operator updates macOS to 27.3+ (or the backport for older branches).
3. No dashboard changes needed.

### CVE-2026-147422 — BoringSSL QUIC race condition → DoS
**Class**: remote unauthenticated DoS. A client opens a QUIC connection and closes its own side at a chosen time, triggering a server-side race and process crash. Memory-corruption consequences not ruled out.
**Affected**: BoringSSL when consumed through a QUIC stack (one known JVM path publicly analyzed; potentially broader — the race is in the shared BoringSSL state machine that every QUIC user of BoringSSL re-enters).

**Popup-nodes exposure — dashboard server-side**:
- We don't negotiate HTTP/3 on `:8080` or `:8443`. Node's `crypto/tls` (OpenSSL 3.5, not BoringSSL) powers both listeners. No QUIC port bound. **Not exposed.**

**Popup-nodes exposure — operator client-side** (revised):
Initially I called this "not exposed because Chrome's QUIC stack is client-side only." That was wrong. The race is in BoringSSL's QUIC state machine, and client-side stacks re-enter the same code via the inverse flow (server closes first). Realistic indirect exposure paths:

1. **QUIC-enabled VPN in the path to the dashboard**. Mullvad's
   WireGuard-over-QUIC transport, ExpressVPN's Lightway-UDP,
   Cloudflare WARP, and a handful of consumer VPNs wrap all
   outbound traffic in QUIC. When the operator's browser makes an
   HTTPS request to the dashboard, the VPN re-wraps the loopback
   bytes in QUIC for the VPN tunnel, so the QUIC state machine IS
   on the path even though the dashboard speaks HTTP/1.1. A
   malicious peer (if any sits between the VPN client and its
   endpoint, or if the VPN endpoint itself is compromised) can
   drive the client into the race. Effect: VPN tunnel crashes →
   operator loses dashboard access until the tunnel reconnects.
   Not a confidentiality issue but an availability one.

2. **Browser's QUIC to third parties while the dashboard tab is
   open**. If the operator has any other tab loading HTTP/3 content
   (most Google properties, Cloudflare-fronted sites, CDN assets)
   and a malicious server on one of those pushes the race, the
   browser's QUIC state machine takes the hit. Memory-corruption
   consequences "not ruled out" means the worst-case outcome is a
   cross-tab UAF — the crashed QUIC session's freed memory could
   be reused by the dashboard tab's allocator before GC reclaims
   it. Same-process heap, shared BoringSSL arena. This is
   speculation until a confirmed-MC PoC drops, but it's the class
   of bug that historically escalates.

3. **DNS-over-QUIC** (DoQ) to Mullvad DNS / Cloudflare 1.1.1.1 /
   Google 8.8.8.8. Operator's DNS resolution path can be crashed
   by a malicious DoQ responder on the network. Effect: dashboard
   unreachable while DoH/DoQ is stuck; falls back to system
   resolver after timeout.

**Mitigation**:
1. **Update the browser.** Chrome / Brave / Edge all auto-patch;
   Chromium 131.0.6778.85+ carries the fix. Safari inherits
   Apple's BoringSSL branch fixed under CVE-2026-114015's patch
   set (the same cluster). Firefox uses `neqo` not BoringSSL for
   QUIC, not affected.
2. **Disable QUIC at the browser layer if you run a QUIC-tunnel
   VPN**. `chrome://flags/#enable-quic` → Disabled. Operator keeps
   the VPN but loses the client-side BoringSSL QUIC entry point.
   In Mullvad Browser: `about:config` → `network.http.http3.enable`
   → false.
3. **Prefer non-QUIC DNS** for the operator's system resolver
   while the fix rolls out (`1.1.1.1` plain DNS, `9.9.9.9`,
   system defaults — avoid DoQ endpoints until Chrome 131+
   is installed).

**Revised verdict**: dashboard server **not exposed**; operator
client exposed to availability + speculative cross-tab memory
issues through QUIC-enabled VPNs, third-party HTTP/3 traffic, and
DoQ. Update the browser and, optionally, disable QUIC at the
browser layer until the fix is universal.

### Summary

Both currently-known BoringSSL CVEs leave our **server posture**
unchanged:
- CVE-2026-114015 is mitigated by our localhost-only bind.
- CVE-2026-147422 server-side is inbound QUIC; we don't run QUIC.

**Operator client posture** requires action for CVE-2026-147422:
updating the browser closes the race; QUIC-enabled VPNs (Mullvad,
WARP, Lightway-UDP) and third-party HTTP/3 traffic in sibling tabs
are realistic paths to a browser crash or — speculatively — a
cross-tab memory issue until the browser patch lands. Disabling
QUIC at the browser layer (`chrome://flags/#enable-quic` /
`network.http.http3.enable`) is a belt-and-suspenders layer until
Chrome 131+ / Safari 27.3+ is universal.

The generic "attack-scenario" matrix earlier in this doc remains
the template for whatever drops next.

## When this doc goes stale

Revisit when:
- A new BoringSSL CVE affects cert-pin comparison or SPKI hash —
  revise Scenario B's localhost-only mitigation if it's shown
  insufficient.
- Our stack starts shipping something that links BoringSSL (e.g.
  if we vendor Chromium per `docs/pq-browser-roadmap.md` path A, we
  take on the server-side risk directly).
