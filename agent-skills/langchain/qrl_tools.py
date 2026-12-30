"""LangChain tools for QRL popup-node.

Each @tool wraps one subsystem. Invocation produces a shell command or
HTTP request. Agents can chain tools (e.g. configure → build → bring-up).

Auto-generated from .claude/skills/qrl-*/SKILL.md by agent-skills/export.py.
"""
from __future__ import annotations
from langchain_core.tools import tool
from typing import Optional

@tool
def qrl_bring_up(args: Optional[str] = None) -> str:
    """Bring up a popup-node stack via docker compose with the right overlay set. Three stacks ship: qrl-popup (chainId 32333), l2-rescue (32334), l2-moscow (32335). Each selects a combination of overlays — base + docker-sock + tls + hardened + seccomp + podman. Side effects: write — creates docker containers, binds ports (8080/8180/8280 dashboard, 9545/9745/9945 exec, 3600/3700/3800 beacon REST). Reads docker/.env for QRL_VARIANT + port overrides.

    When to invoke: After qrl-configure + qrl-build, operator wants a running stack. Switching overlays (e.g. adding hardened + seccomp). Bringing up a sibling L2 stack.
    """
    # Invocation — see .claude/skills/qrl-bring-up/SKILL.md for the exact
    # CLI or HTTP call. This stub returns the skill's reference so the
    # calling agent can decide how to proceed.
    return "Run skill 'qrl-bring-up' per .claude/skills/qrl-bring-up/SKILL.md"


@tool
def qrl_build(args: Optional[str] = None) -> str:
    """Build the four popup-node docker images (gqrl, beacon, validator, dashboard) from source. Variant-aware — gqrl is built against `qrl-2.0/upstream/go-qrl` for standard, or `qrl-2.0/variants/{rescue-edition,moscow-chill}` for the sibling L2s. After building, the gqrl image must be tagged `qrl-gqrl:$QRL_VARIANT` since that's what the compose file references. Side effects: write — builds docker images, writes to local docker image store. Non-destructive to chain state.

    When to invoke: First-time build after a fresh clone. Source changed in status-server.js / dashboard-v2.html / lib/. Variant source changed under qrl-2.0/variants/. Base image digest refresh. CI reproducibility check.
    """
    # Invocation — see .claude/skills/qrl-build/SKILL.md for the exact
    # CLI or HTTP call. This stub returns the skill's reference so the
    # calling agent can decide how to proceed.
    return "Run skill 'qrl-build' per .claude/skills/qrl-build/SKILL.md"


@tool
def qrl_chain_reset(args: Optional[str] = None) -> str:
    """DESTRUCTIVE. Wipes chain state across one or all three stacks, regenerates genesis, re-inits gqrl chaindata, brings everything back up. Keystores under docker/data/dashboard-home/ survive. Use when a chain is stuck (fork divergence, "Too deep reorg", Pebble LOCK race) OR after a variant/chainId change. Side effects: DESTRUCTIVE — removes all gqrl + beacon-chain state. Named volumes AND bind-mounted dirs both wiped. Operator keystores under docker/data/dashboard-home/ are preserved.

    When to invoke: Chain stuck in "Too deep reorg" after a dashboard recreate. Switching variant/chainId mid-chain (genesis hash mismatch). Pebble LOCK persisting across container restarts. Clean slate for a repeatable test.
    """
    # Invocation — see .claude/skills/qrl-chain-reset/SKILL.md for the exact
    # CLI or HTTP call. This stub returns the skill's reference so the
    # calling agent can decide how to proceed.
    return "Run skill 'qrl-chain-reset' per .claude/skills/qrl-chain-reset/SKILL.md"


@tool
def qrl_compose_overlays(args: Optional[str] = None) -> str:
    """Six composable docker-compose overlays layer on top of the base. Pick a subset to hit the security/TLS/runtime posture you want. Compose merges per-service: last-overlay-wins for scalars, append for lists, merge for maps. Side effects: none at config-time (compose files are declarative). Takes effect on the next `docker compose up -d`.

    When to invoke: Operator wants a different security posture than the default. Switching from docker to rootless podman. Adding/removing TLS. Debugging whether a flag came from the base or an overlay.
    """
    # Invocation — see .claude/skills/qrl-compose-overlays/SKILL.md for the exact
    # CLI or HTTP call. This stub returns the skill's reference so the
    # calling agent can decide how to proceed.
    return "Run skill 'qrl-compose-overlays' per .claude/skills/qrl-compose-overlays/SKILL.md"


@tool
def qrl_configure(args: Optional[str] = None) -> str:
    """One-time wizard that generates docker/.env, jwtsecrets, and the per-node bind-mount data dirs for a fresh popup-node clone. Run once before the first `docker compose up`, and again any time you want to switch variant or chainId. Side effects: write — creates docker/.env, docker/data/{config,node[1-4],beacon-node[1-4]}/, docker/data/jwtsecret, docker/data/config/{genesis.json,genesis.ssz,config.yml}. Idempotent against existing chaindata (skips init if chaindata/ exists).

    When to invoke: Fresh clone of qrl-popup-nodes. Operator needs the .env + jwtsecrets + data dirs created. OR switching between standard / rescue-edition / moscow-chill variants. OR regenerating after a destructive full-reset.
    """
    # Invocation — see .claude/skills/qrl-configure/SKILL.md for the exact
    # CLI or HTTP call. This stub returns the skill's reference so the
    # calling agent can decide how to proceed.
    return "Run skill 'qrl-configure' per .claude/skills/qrl-configure/SKILL.md"


@tool
def qrl_publish(args: Optional[str] = None) -> str:
    """Sync the publication-eligible subset of the repo to pq-cybarg/qrl-popup-nodes on GitHub. Scrubs identifying strings (OS usernames, maintainer names, pre-RC1 OPSEC-leak genesis alloc). Opsec audit refuses to push on leak. Maintainer-only tool. Side effects: write — clones pq-cybarg/qrl-popup-nodes to /tmp/qrl-popup-publish-TIMESTAMP, rsyncs a subset, scrubs text files, runs opsec audit, commits + pushes to origin main. Refuses with exit 1 if any pattern in BASE_PATTERNS appears in a text file after scrub.

    When to invoke: Shipping a new version to the public remote after local commits land. Dry-run audit before a sensitive release. NOT called by regular operators — this is maintainer scope.
    """
    # Invocation — see .claude/skills/qrl-publish/SKILL.md for the exact
    # CLI or HTTP call. This stub returns the skill's reference so the
    # calling agent can decide how to proceed.
    return "Run skill 'qrl-publish' per .claude/skills/qrl-publish/SKILL.md"


@tool
def qrl_release_signing(args: Optional[str] = None) -> str:
    """Build + sign + verify docker-image releases with ML-DSA-87 (FIPS 204 Level 5). Produces two signed manifests — SHA3-384SUMS.txt (primary, CNSA 2.0 approved) and SHA256SUMS.txt (legacy for pre-RC1 consumers). Each manifest independently signed by the same ML-DSA-87 key. Side effects: write — build-images.sh writes `.oci.tar` to docker/out/. sign-images.sh writes SHA3-384SUMS.txt + SHA3-384SUMS.txt.qrlsig + SHA256SUMS.txt + SHA256SUMS.txt.qrlsig. verify-images.sh is read-only.

    When to invoke: Producing a tagged release of popup-node images. Verifying a received release before `docker load`. Auditing CNSA 2.0 hash compliance. Checking release authenticity against a pinned public key.
    """
    # Invocation — see .claude/skills/qrl-release-signing/SKILL.md for the exact
    # CLI or HTTP call. This stub returns the skill's reference so the
    # calling agent can decide how to proceed.
    return "Run skill 'qrl-release-signing' per .claude/skills/qrl-release-signing/SKILL.md"


@tool
def qrl_snapshots(args: Optional[str] = None) -> str:
    """Compose-aware chain-snapshot tool. Pauses the stack, snapshots all bind-mounted chain state + named volumes into a single tarball under docker/snapshots/, un-pauses. Supports save, restore, list, delete, and fork (clone a snapshot into a new variant's data dir). Side effects: write — pauses compose project, reads data/ + named volumes, writes tarball + JSON metadata. Restore overwrites data/ + named volumes. Fork writes to the destination variant's data dir.

    When to invoke: Before a destructive experiment (variant swap, chain reset). Preserving a known-good state before an upgrade. Cloning a producing chain into another variant's bind-mount for comparison. Rolling back a bad reset.
    """
    # Invocation — see .claude/skills/qrl-snapshots/SKILL.md for the exact
    # CLI or HTTP call. This stub returns the skill's reference so the
    # calling agent can decide how to proceed.
    return "Run skill 'qrl-snapshots' per .claude/skills/qrl-snapshots/SKILL.md"


@tool
def qrl_staking(args: Optional[str] = None) -> str:
    """Non-custodial deposit flow for new validators and voluntary-exit submission. The dashboard produces ABI-encoded calldata for the deposit contract's `deposit(bytes,bytes,bytes,bytes,bytes32)` — operator signs the raw tx locally with their funding wallet and submits the signed hex back through the proxy. Side effects: write — build-deposit-call is read-only (pure calldata generation). submit-signed-deposit forwards to execution-layer qrl_sendRawTransaction and may create an on-chain tx. mTLS gated under `/api/staking/` prefix.

    When to invoke: Operator has a validator keypair (pubkey + withdrawal_credentials + DepositData signature + deposit_data_root) and wants to submit a new validator deposit. Operator wants to voluntary-exit an existing validator.
    """
    # Invocation — see .claude/skills/qrl-staking/SKILL.md for the exact
    # CLI or HTTP call. This stub returns the skill's reference so the
    # calling agent can decide how to proceed.
    return "Run skill 'qrl-staking' per .claude/skills/qrl-staking/SKILL.md"


@tool
def qrl_tls(args: Optional[str] = None) -> str:
    """Three-tier TLS strategy for popup-node control planes. Browser tier (:8080 Ed25519 + X25519MLKEM768), full-PQ tier (:8443 ML-DSA-87 + X25519MLKEM768), optional MTC tier (future). Includes local CA setup, mTLS client cert issuance, Chrome SPKI-pin launcher. Side effects: write — creates docker/tls/{cert.pem,key.pem,ed25519.{cert,key},mldsa-tls.{cert,key},qrl-local-ca/root.{cert,key},clients/<cn>/*.{cert,key,p12}}. install-qrl-root-ca.sh writes to /Library/Keychains/System.keychain (macOS, needs sudo) or /usr/local/share/ca-certificates/ (Debian/Ubuntu via sudo).

    When to invoke: Operator wants a green padlock in Chrome/Brave/Safari/Firefox for the dashboard. Wants full post-quantum handshake (openssl 3.5+ client). Needs client-cert-gated mutating API calls. Issuing operator certs. Rotating the local CA.
    """
    # Invocation — see .claude/skills/qrl-tls/SKILL.md for the exact
    # CLI or HTTP call. This stub returns the skill's reference so the
    # calling agent can decide how to proceed.
    return "Run skill 'qrl-tls' per .claude/skills/qrl-tls/SKILL.md"


@tool
def qrl_validator(args: Optional[str] = None) -> str:
    """Beacon REST proxy slice — validator summary, paginated list with sort/filter, proposer+attester duties per epoch, local-keystore enumeration, and a 64-epoch rolling history ring buffer for reward deltas. Side effects: read-only on all endpoints. Server-side background poller writes to in-memory ring (no persistence). None of these routes are mTLS-gated.

    When to invoke: Rendering the VALIDATORS or REWARDS tabs. Verifying all validators are active after bring-up. Checking who's supposed to propose in the current epoch. Enumerating keystores under docker/data/dashboard-home/. Pulling per-validator effective-balance history for charting.
    """
    # Invocation — see .claude/skills/qrl-validator/SKILL.md for the exact
    # CLI or HTTP call. This stub returns the skill's reference so the
    # calling agent can decide how to proceed.
    return "Run skill 'qrl-validator' per .claude/skills/qrl-validator/SKILL.md"


@tool
def qrl_variants(args: Optional[str] = None) -> str:
    """Three variant trees share the dashboard + beacon but ship different gqrl execution clients with distinct precompile sets. standard (chainId 32333, QIP #46 canonical), rescue-edition (32334, adds 0x20 Rescue-Prime + 0x21 STARK verifier + 0x1f mldsa87-with-addr), moscow-chill (32335, keccak-512 block hash + alt consensus). Side effects: write — rebuilds gqrl image for the variant, retags, recreates gqrl containers. Does NOT touch chain state unless followed by full-reset. Variant switch mid-chain will fail with "database contains incompatible genesis".

    When to invoke: Operator wants to switch what the primary stack runs. Comparing precompile behavior across variants. Testing a variant's new opcode or gas schedule. Cloning producing state from one variant to another via snapshot fork.
    """
    # Invocation — see .claude/skills/qrl-variants/SKILL.md for the exact
    # CLI or HTTP call. This stub returns the skill's reference so the
    # calling agent can decide how to proceed.
    return "Run skill 'qrl-variants' per .claude/skills/qrl-variants/SKILL.md"


@tool
def qrl_wallet(args: Optional[str] = None) -> str:
    """PQ wallet keystore with three tiers of password handling. Tier 1 server-side Argon2id + ML-DSA-87 keygen (default), tier 2 browser-side Argon2id via WASM, tier 3 Unix socket + OS keychain. All tiers produce identical on-disk keystores (argon2id + AES-256-GCM) at `$HOME/.qrl-dashboard/keystores/<walletId>.json`. Side effects: write — creates/reads keystore files under `$HOME/.qrl-dashboard/keystores/`. Mode 0600. No password ever logged. Wallet operations are mTLS-gated when docker-compose.tls.yaml is applied (QRL_TLS_CLIENT_CA set).

    When to invoke: Operator creating a wallet for localnet staking or dev-test tx signing. Unlocking an existing keystore to produce an ML-DSA-87 signature. Listing available wallets. Verifying a wallet's keystore unlocks with a given password.
    """
    # Invocation — see .claude/skills/qrl-wallet/SKILL.md for the exact
    # CLI or HTTP call. This stub returns the skill's reference so the
    # calling agent can decide how to proceed.
    return "Run skill 'qrl-wallet' per .claude/skills/qrl-wallet/SKILL.md"
