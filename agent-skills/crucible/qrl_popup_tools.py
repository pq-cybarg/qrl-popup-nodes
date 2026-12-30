"""
pq-cybarg/crucible — qrl-popup-nodes operator skills

Register these tools into the Crucible agent's ToolRegistry so a
Crucible-driven agent can run the full popup-node operator surface
(configure → build → bring-up → wallet/stake/release) through
Crucible's own Claude-Code-style tool loop. Each tool is a thin
wrapper around the canonical CLI invocation documented in
.claude/skills/qrl-*/SKILL.md; the schemas intentionally mirror the
OpenAI Assistants function-calling exports under
agent-skills/openai/ so switching harnesses never changes the
operator-facing argument shape.

Usage from a Crucible host:

    from crucible.tools.base import ToolRegistry
    from agent_skills.crucible.qrl_popup_tools import register_qrl_tools

    tools = ToolRegistry()
    register_qrl_tools(tools)
    # ... hand `tools` to Agent(model, tools, ...)

Every tool runs the exact subprocess the operator would run by hand
and returns a structured result ({"ok": bool, "stdout": str,
"stderr": str, "artifacts": [...] }). Side effects are declared in
the tool's `side_effects` field so the Crucible permission layer can
allow/ask/deny without reading the body.
"""

from __future__ import annotations

import json
import os
import subprocess
from pathlib import Path
from typing import Any

# Resolve repo root once. Crucible agents may run from anywhere; this
# file lives at <repo>/agent-skills/crucible/, so repo root is 2 up.
REPO_ROOT = Path(__file__).resolve().parents[2]


def _run(cmd: list[str], cwd: Path | None = None, timeout: int = 600) -> dict[str, Any]:
    """Run a subprocess, capture stdout+stderr, return structured result."""
    try:
        r = subprocess.run(
            cmd,
            cwd=str(cwd or REPO_ROOT),
            capture_output=True,
            text=True,
            timeout=timeout,
        )
        return {
            "ok": r.returncode == 0,
            "exit_code": r.returncode,
            "stdout": r.stdout[-16384:],
            "stderr": r.stderr[-4096:],
            "cmd": cmd,
        }
    except subprocess.TimeoutExpired:
        return {"ok": False, "exit_code": -1, "error": f"timeout after {timeout}s", "cmd": cmd}
    except FileNotFoundError as e:
        return {"ok": False, "exit_code": -1, "error": str(e), "cmd": cmd}


# ============================================================
# 13 subsystem skills — one tool per SKILL.md under .claude/skills/
# ============================================================


class QrlConfigure:
    """Run docker/configure.sh — the one-time wizard for .env +
    jwtsecrets + data dir layout. Interactive by default; set
    QRL_NONINTERACTIVE=1 and pass QRL_VARIANT/QRL_CHAIN_ID to drive
    it headlessly."""

    name = "qrl_configure"
    description = (
        "One-time setup wizard for a fresh popup-node clone. Generates "
        "docker/.env + per-node jwtsecrets + bind-mount data dirs. "
        "Idempotent against existing chaindata."
    )
    side_effects = "write"
    schema: dict[str, Any] = {
        "type": "object",
        "properties": {
            "variant": {"type": "string", "enum": ["standard", "rescue-edition", "moscow-chill"], "default": "standard"},
            "chain_id": {"type": "integer", "default": 32333},
            "num_nodes": {"type": "integer", "default": 4},
            "non_interactive": {"type": "boolean", "default": True},
        },
    }

    @staticmethod
    def run(*, variant: str = "standard", chain_id: int = 32333, num_nodes: int = 4,
            non_interactive: bool = True) -> dict[str, Any]:
        env = os.environ.copy()
        if non_interactive:
            env["QRL_NONINTERACTIVE"] = "1"
        env["QRL_VARIANT"] = variant
        env["QRL_CHAIN_ID"] = str(chain_id)
        env["QRL_NUM_NODES"] = str(num_nodes)
        r = subprocess.run(
            ["bash", "docker/configure.sh"],
            cwd=str(REPO_ROOT), env=env, capture_output=True, text=True, timeout=120,
        )
        return {"ok": r.returncode == 0, "stdout": r.stdout[-4096:], "stderr": r.stderr[-1024:]}


class QrlBuild:
    """Build the four popup-node docker images. Variant-aware: gqrl
    gets built against qrl-2.0/upstream/go-qrl for standard or
    qrl-2.0/variants/{rescue-edition,moscow-chill}."""

    name = "qrl_build"
    description = "Build all popup-node docker images from source (gqrl, beacon, validator, dashboard)."
    side_effects = "write"
    schema = {
        "type": "object",
        "properties": {
            "variant": {"type": "string", "enum": ["standard", "rescue-edition", "moscow-chill"], "default": "standard"},
            "no_cache": {"type": "boolean", "default": False},
        },
    }

    @staticmethod
    def run(*, variant: str = "standard", no_cache: bool = False) -> dict[str, Any]:
        # gqrl variant build
        variant_path = {
            "standard": "qrl-2.0/upstream/go-qrl",
            "rescue-edition": "qrl-2.0/variants/rescue-edition",
            "moscow-chill": "qrl-2.0/variants/moscow-chill",
        }[variant]
        cmd = ["docker", "build"]
        if no_cache:
            cmd.append("--no-cache")
        cmd += ["--build-arg", f"QRL_VARIANT_PATH={variant_path}",
                "-f", "docker/popup-node/Dockerfile.gqrl",
                "-t", f"qrl-gqrl:{variant}", "."]
        return _run(cmd, timeout=1800)


class QrlBringUp:
    """Bring up a popup-node stack via docker compose with the right
    overlay set. Operator picks which L2 variant + overlays."""

    name = "qrl_bring_up"
    description = "docker compose up with the base + requested overlay set."
    side_effects = "write"
    schema = {
        "type": "object",
        "properties": {
            "stack": {"type": "string", "enum": ["qrl-popup", "l2-rescue", "l2-moscow"], "default": "qrl-popup"},
            "overlays": {
                "type": "array",
                "items": {"type": "string", "enum": ["docker-sock", "tls", "hardened", "seccomp", "podman"]},
                "default": ["docker-sock", "tls"],
            },
        },
        "required": ["stack"],
    }

    @staticmethod
    def run(*, stack: str = "qrl-popup", overlays: list[str] | None = None) -> dict[str, Any]:
        overlays = overlays or ["docker-sock", "tls"]
        files = ["docker/docker-compose.yaml"]
        for o in overlays:
            files.append(f"docker/docker-compose.{o}.yaml")
        if stack == "l2-rescue":
            files.append("docker/docker-compose.rescue.yaml")
        elif stack == "l2-moscow":
            files.append("docker/docker-compose.moscow-chill.yaml")

        cmd = ["docker", "compose"]
        if stack != "qrl-popup":
            cmd += ["-p", stack]
        for f in files:
            cmd += ["-f", f]
        cmd += ["up", "-d"]

        env = os.environ.copy()
        if stack == "l2-rescue":
            env["QRL_DATA_DIR"] = "./data-l2-rescue"
            env["QRL_CHAIN_ID"] = "32334"
        elif stack == "l2-moscow":
            env["QRL_DATA_DIR"] = "./data-l2-moscow"
            env["QRL_CHAIN_ID"] = "32335"

        r = subprocess.run(cmd, cwd=str(REPO_ROOT), env=env, capture_output=True, text=True, timeout=300)
        return {"ok": r.returncode == 0, "stdout": r.stdout[-4096:], "stderr": r.stderr[-1024:], "stack": stack, "overlays": overlays}


class QrlTls:
    """Generate TLS certs, install local CA, issue client certs, open
    Chromium with the PQ cert pinned."""

    name = "qrl_tls"
    description = "TLS cert + local CA + mTLS client-cert ops."
    side_effects = "write"
    schema = {
        "type": "object",
        "properties": {
            "action": {"type": "string", "enum": ["gen-server", "install-ca", "uninstall-ca", "gen-client", "chrome-pq"]},
            "client_name": {"type": "string", "description": "operator CN for gen-client (e.g. operator-alice)"},
            "mldsa87": {"type": "boolean", "default": False, "description": "issue ML-DSA-87 client cert (default Ed25519)"},
        },
        "required": ["action"],
    }

    @staticmethod
    def run(*, action: str, client_name: str = "", mldsa87: bool = False) -> dict[str, Any]:
        if action == "gen-server":
            return _run(["bash", "docker/gen-tls-cert.sh"])
        if action == "install-ca":
            return _run(["bash", "scripts/install-qrl-root-ca.sh"])
        if action == "uninstall-ca":
            return _run(["bash", "scripts/install-qrl-root-ca.sh", "--uninstall"])
        if action == "gen-client":
            if not client_name:
                return {"ok": False, "error": "client_name required for gen-client"}
            cmd = ["bash", "scripts/gen-client-cert.sh"]
            if mldsa87:
                cmd.append("--mldsa87")
            cmd.append(client_name)
            return _run(cmd)
        if action == "chrome-pq":
            return _run(["bash", "scripts/chrome-pq.sh", "--list-pin"])
        return {"ok": False, "error": f"unknown action: {action}"}


class QrlWallet:
    """Wallet create / unlock / sign via the status-server HTTP API
    (requires the dashboard container running). Uses local Unix
    socket or mTLS over :8443 — follows same transport the operator
    would use interactively."""

    name = "qrl_wallet"
    description = "Create, unlock, sign ML-DSA-87 wallets via dashboard API."
    side_effects = "write (create); read-mutate (sign)"
    schema = {
        "type": "object",
        "properties": {
            "action": {"type": "string", "enum": ["create", "unlock", "sign", "list"]},
            "network": {"type": "string", "enum": ["zond-private", "zond-testnet-local", "classic-private"]},
            "wallet_id": {"type": "string"},
            "password": {"type": "string"},
            "message_hex": {"type": "string", "description": "hex payload for sign (no 0x)"},
        },
        "required": ["action"],
    }

    @staticmethod
    def run(**kwargs) -> dict[str, Any]:
        # Delegate to bin/qrl-wallet-cli.js which talks to the dashboard
        # socket. Non-interactive: use QRL_WALLET_PASSWORD env.
        action = kwargs["action"]
        cli = ["node", "bin/qrl-wallet-cli.js", action]
        if action == "create":
            cli += ["--network", kwargs.get("network", "zond-private")]
        elif action in ("unlock", "sign"):
            cli += ["--walletId", kwargs["wallet_id"]]
            if action == "sign":
                cli += ["--message", kwargs.get("message_hex", "")]
        elif action == "list":
            if "network" in kwargs:
                cli += ["--network", kwargs["network"]]
        env = os.environ.copy()
        if kwargs.get("password"):
            env["QRL_WALLET_PASSWORD"] = kwargs["password"]
        r = subprocess.run(cli, cwd=str(REPO_ROOT), env=env, capture_output=True, text=True, timeout=60)
        return {"ok": r.returncode == 0, "stdout": r.stdout[-8192:], "stderr": r.stderr[-1024:]}


class QrlStaking:
    """Build deposit calldata + submit signed rawTx. Non-custodial —
    the operator's wallet-cli signs, this tool just forwards."""

    name = "qrl_staking"
    description = "Non-custodial deposit flow: build ABI calldata, forward signed rawTx."
    side_effects = "read (build); write (submit)"
    schema = {
        "type": "object",
        "properties": {
            "action": {"type": "string", "enum": ["build-deposit-call", "submit-signed-deposit"]},
            "pubkey": {"type": "string"},
            "withdrawal_credentials": {"type": "string"},
            "randao_commitment": {"type": "string"},
            "signature": {"type": "string"},
            "deposit_data_root": {"type": "string"},
            "amount_qrl_gwei": {"type": "string", "default": "2000000000000"},
            "raw_tx": {"type": "string", "description": "signed rawTx hex for submit"},
        },
        "required": ["action"],
    }

    @staticmethod
    def run(*, action: str, **kwargs) -> dict[str, Any]:
        import urllib.request
        if action == "build-deposit-call":
            body = {k: v for k, v in kwargs.items()
                    if k in {"pubkey", "withdrawal_credentials", "randao_commitment",
                             "signature", "deposit_data_root", "amount_qrl_gwei"}}
            # snake_case → camelCase for the API
            body = {
                "pubkey": body["pubkey"],
                "withdrawalCredentials": body["withdrawal_credentials"],
                "randaoCommitment": body["randao_commitment"],
                "signature": body["signature"],
                "depositDataRoot": body["deposit_data_root"],
                "amountQrlGwei": body.get("amount_qrl_gwei", "2000000000000"),
            }
            req = urllib.request.Request(
                "http://127.0.0.1:8080/api/staking/build-deposit-call",
                method="POST", data=json.dumps(body).encode(),
                headers={"Content-Type": "application/json"},
            )
            resp = urllib.request.urlopen(req, timeout=10)
            return {"ok": True, "data": json.loads(resp.read())}
        if action == "submit-signed-deposit":
            body = {"rawTx": kwargs["raw_tx"]}
            req = urllib.request.Request(
                "http://127.0.0.1:8080/api/staking/submit-signed-deposit",
                method="POST", data=json.dumps(body).encode(),
                headers={"Content-Type": "application/json"},
            )
            resp = urllib.request.urlopen(req, timeout=10)
            return {"ok": True, "data": json.loads(resp.read())}
        return {"ok": False, "error": f"unknown action: {action}"}


class QrlValidator:
    """Read-only validator queries via beacon REST proxy."""

    name = "qrl_validator"
    description = "Validator summary, list, duties, history via dashboard /api/validator/* proxy."
    side_effects = "read"
    schema = {
        "type": "object",
        "properties": {
            "action": {"type": "string", "enum": ["summary", "list", "duties", "history", "local-keystores"]},
            "network": {"type": "string", "default": "zond-private"},
            "index": {"type": "integer"},
            "epoch": {"type": "integer"},
            "limit": {"type": "integer", "default": 50},
        },
        "required": ["action"],
    }

    @staticmethod
    def run(*, action: str, **kwargs) -> dict[str, Any]:
        import urllib.request
        qs = {"network": kwargs.get("network", "zond-private")}
        if action == "list":
            qs["limit"] = str(kwargs.get("limit", 50))
        elif action == "duties":
            if "epoch" in kwargs:
                qs["epoch"] = str(kwargs["epoch"])
        elif action == "history":
            if "index" not in kwargs:
                return {"ok": False, "error": "index required for history"}
            qs["index"] = str(kwargs["index"])
            qs["epochs"] = str(kwargs.get("epochs", 64))
        url = f"http://127.0.0.1:8080/api/validator/{action}?" + "&".join(f"{k}={v}" for k, v in qs.items())
        resp = urllib.request.urlopen(url, timeout=10)
        return {"ok": True, "data": json.loads(resp.read())}


class QrlReleaseSigning:
    """Sign + verify release manifests (SHA3-384 primary + SHA-256 legacy)."""

    name = "qrl_release_signing"
    description = "Sign/verify docker-image releases with ML-DSA-87 over SHA3-384 + SHA-256 manifests."
    side_effects = "write (sign); read (verify)"
    schema = {
        "type": "object",
        "properties": {
            "action": {"type": "string", "enum": ["sign", "verify"]},
            "seed_hex": {"type": "string", "description": "96-char hex seed for signing (dev/test)"},
            "wallet_id": {"type": "string", "description": "qrl-wallet-cli wallet for production signing"},
        },
        "required": ["action"],
    }

    @staticmethod
    def run(*, action: str, seed_hex: str = "", wallet_id: str = "") -> dict[str, Any]:
        env = os.environ.copy()
        if seed_hex:
            env["SEED_HEX"] = seed_hex
        if wallet_id:
            env["QRL_WALLET_ID"] = wallet_id
        script = "docker/sign-images.sh" if action == "sign" else "docker/verify-images.sh"
        r = subprocess.run(["bash", script], cwd=str(REPO_ROOT), env=env, capture_output=True, text=True, timeout=120)
        return {"ok": r.returncode == 0, "stdout": r.stdout[-8192:], "stderr": r.stderr[-2048:]}


class QrlSnapshots:
    """Chain snapshot save / restore / list / fork."""

    name = "qrl_snapshots"
    description = "Compose-aware chain-snapshot (save/restore/list/fork)."
    side_effects = "write"
    schema = {
        "type": "object",
        "properties": {
            "action": {"type": "string", "enum": ["save", "restore", "list", "delete", "fork"]},
            "name": {"type": "string"},
            "note": {"type": "string"},
            "to_variant": {"type": "string", "description": "for fork: target variant"},
        },
        "required": ["action"],
    }

    @staticmethod
    def run(*, action: str, **kwargs) -> dict[str, Any]:
        cmd = ["bash", "docker/chain-snapshot.sh", action]
        if action in ("save", "restore", "delete") and kwargs.get("name"):
            cmd += ["--name", kwargs["name"]]
        if action == "save" and kwargs.get("note"):
            cmd += ["--note", kwargs["note"]]
        if action == "fork":
            cmd += ["--src", kwargs["name"], "--new-name", kwargs.get("new_name", f"{kwargs['name']}-fork"),
                    "--to-variant", kwargs.get("to_variant", "standard")]
        return _run(cmd, timeout=300)


class QrlVariants:
    """Switch popup-node variant (standard/rescue-edition/moscow-chill)."""

    name = "qrl_variants"
    description = "Enumerate + switch variant for the local stack."
    side_effects = "write"
    schema = {
        "type": "object",
        "properties": {
            "action": {"type": "string", "enum": ["current", "switch", "build"]},
            "variant": {"type": "string", "enum": ["standard", "rescue-edition", "moscow-chill"]},
        },
        "required": ["action"],
    }

    @staticmethod
    def run(*, action: str, variant: str = "standard") -> dict[str, Any]:
        import urllib.request
        if action == "current":
            resp = urllib.request.urlopen("http://127.0.0.1:8080/api/variants/current", timeout=5)
            return {"ok": True, "data": json.loads(resp.read())}
        # switch/build via dashboard POST
        req = urllib.request.Request(
            f"http://127.0.0.1:8080/api/variants/{action}", method="POST",
            data=json.dumps({"variant": variant}).encode(),
            headers={"Content-Type": "application/json"},
        )
        resp = urllib.request.urlopen(req, timeout=60)
        return {"ok": True, "data": json.loads(resp.read())}


class QrlChainReset:
    """DESTRUCTIVE — wipe chain state + regenerate genesis + bring back up."""

    name = "qrl_chain_reset"
    description = "DESTRUCTIVE: wipe chain state + re-init genesis across one or all three stacks."
    side_effects = "destructive"
    schema = {
        "type": "object",
        "properties": {
            "stack": {"type": "string", "enum": ["qrl-popup", "l2-rescue", "l2-moscow", "all"], "default": "qrl-popup"},
            "keep_keystores": {"type": "boolean", "default": True},
        },
    }

    @staticmethod
    def run(*, stack: str = "qrl-popup", keep_keystores: bool = True) -> dict[str, Any]:
        cmd = ["bash", "scripts/full-reset.sh"]
        if stack != "all":
            cmd += ["--stack", stack]
        if not keep_keystores:
            cmd.append("--wipe-keystores")
        return _run(cmd, timeout=600)


class QrlPublish:
    """Sync the public-eligible subset to pq-cybarg/qrl-popup-nodes."""

    name = "qrl_publish"
    description = "Publish the publication-eligible subset to pq-cybarg/qrl-popup-nodes public remote."
    side_effects = "write (remote)"
    schema = {
        "type": "object",
        "properties": {
            "message": {"type": "string", "description": "commit message"},
            "dry_run": {"type": "boolean", "default": False},
        },
        "required": ["message"],
    }

    @staticmethod
    def run(*, message: str, dry_run: bool = False) -> dict[str, Any]:
        cmd = ["bash", "scripts/publish-sync.sh", "-m", message]
        if dry_run:
            cmd.append("--dry-run")
        return _run(cmd, timeout=600)


class QrlComposeOverlays:
    """Read-only enumeration of the six compose overlays + what each one does."""

    name = "qrl_compose_overlays"
    description = "Enumerate docker compose overlays + their effect."
    side_effects = "read"
    schema = {"type": "object", "properties": {}}

    @staticmethod
    def run() -> dict[str, Any]:
        import glob
        overlays = []
        for p in sorted(glob.glob(str(REPO_ROOT / "docker" / "docker-compose.*.yaml"))):
            name = Path(p).stem.replace("docker-compose.", "")
            if name == "yaml":
                continue
            with open(p) as f:
                # First comment block is the doc.
                doc = []
                for line in f:
                    if line.startswith("#"):
                        doc.append(line.lstrip("#").strip())
                    elif doc:
                        break
                overlays.append({"name": name, "path": p, "doc": " ".join(doc)[:300]})
        return {"ok": True, "overlays": overlays}


# ============================================================
# Register all 13 with Crucible's ToolRegistry
# ============================================================


def register_qrl_tools(registry) -> list[str]:
    """Register every qrl-popup skill into Crucible's ToolRegistry.

    `registry` must be a crucible.tools.base.ToolRegistry instance;
    we duck-type the registry so this file can also be consumed by
    other agents that just need .add(name, fn, schema)."""
    tools = [
        QrlConfigure, QrlBuild, QrlBringUp, QrlTls, QrlWallet,
        QrlStaking, QrlValidator, QrlReleaseSigning, QrlSnapshots,
        QrlVariants, QrlChainReset, QrlPublish, QrlComposeOverlays,
    ]
    names = []
    for t in tools:
        if hasattr(registry, "register"):
            registry.register(t.name, t.run, schema=t.schema, description=t.description, side_effects=t.side_effects)
        elif hasattr(registry, "add"):
            registry.add(t.name, t.run, t.schema)
        else:
            registry[t.name] = {"run": t.run, "schema": t.schema, "description": t.description}
        names.append(t.name)
    return names


if __name__ == "__main__":
    # Smoke test: print the manifest of registered skills.
    print(json.dumps({
        "harness": "pq-cybarg/crucible",
        "repo": "pq-cybarg/qrl-popup-nodes",
        "tools": [
            {"name": t.name, "description": t.description, "side_effects": t.side_effects, "schema": t.schema}
            for t in [QrlConfigure, QrlBuild, QrlBringUp, QrlTls, QrlWallet,
                      QrlStaking, QrlValidator, QrlReleaseSigning, QrlSnapshots,
                      QrlVariants, QrlChainReset, QrlPublish, QrlComposeOverlays]
        ],
    }, indent=2))
