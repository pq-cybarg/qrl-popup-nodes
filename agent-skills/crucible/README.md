# pq-cybarg/crucible — qrl-popup-nodes operator skills

Crucible is pq-cybarg's local LLM censorship lab + agentic harness:
<https://github.com/pq-cybarg/crucible>. Its `backend/crucible/agent.py`
runs a Claude-Code-style tool loop with `read · write · edit ·
multi_edit · list_dir · grep · glob · bash · web_fetch · todo_write`
tools out of the box, plus whatever an operator registers into its
`crucible.tools.base.ToolRegistry`.

This module registers 13 **qrl-popup-nodes** operator skills into the
Crucible tool loop so a Crucible-driven agent can run the full
popup-node operator surface — configure / build / bring-up / wallet /
stake / release / variants — from a Crucible session.

## Mounting the tools

```python
from crucible.tools.base import ToolRegistry
from crucible.agent import Agent
from crucible.model import Model   # whichever Crucible Model you use

# Import this module from wherever you clone qrl-popup-nodes:
import sys
sys.path.insert(0, "/path/to/qrl-popup-nodes")
from agent_skills.crucible.qrl_popup_tools import register_qrl_tools

tools = ToolRegistry()
register_qrl_tools(tools)      # adds all 13 qrl_* tools

agent = Agent(Model.auto(), tools, policy=ask_on_destructive())
```

## Tool manifest

| Tool | Side effects | Scope |
|---|---|---|
| `qrl_configure` | write | .env + jwtsecrets + data dirs |
| `qrl_build` | write | all 4 docker images, variant-aware |
| `qrl_bring_up` | write | docker compose up + overlay selection |
| `qrl_tls` | write | cert gen, CA install, mTLS client certs |
| `qrl_wallet` | write/read | create/unlock/sign ML-DSA-87 keystores |
| `qrl_staking` | read/write | deposit calldata + signed-tx forward |
| `qrl_validator` | read | beacon REST proxy slice |
| `qrl_release_signing` | write/read | SHA3-384 + SHA-256 release signing |
| `qrl_snapshots` | write | chain snapshot save/restore/fork |
| `qrl_variants` | write | switch between standard/rescue/moscow |
| `qrl_chain_reset` | DESTRUCTIVE | wipe + re-init chain |
| `qrl_publish` | write (remote) | sync to public remote |
| `qrl_compose_overlays` | read | enumerate overlay docs |

## Running the smoke test

```sh
python3 agent-skills/crucible/qrl_popup_tools.py | jq '.tools | length'
# → 13
```

## Related

- `agent-skills/crucible-dreadnode/` carries a separate skill
  catalog targeting the unrelated Dreadnode Crucible challenge
  framework. The two are name-only collisions; this directory is
  for pq-cybarg's Crucible, which is a local Claude-Code-style
  agent harness.
- The canonical skill definitions live at
  `.claude/skills/qrl-*/SKILL.md`. This file is a projection of
  those into the pq-cybarg/crucible tool-loop shape.
