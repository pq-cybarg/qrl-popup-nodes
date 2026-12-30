#!/usr/bin/env python3
"""
Multi-harness skill exporter.

Reads the canonical `.claude/skills/qrl-*/SKILL.md` files (YAML frontmatter +
markdown body) and emits projections for every popular AI agent harness.

Supported targets (all written relative to repo root):

  .cursor/rules/qrl-*.mdc                 Cursor (frontmatter + body)
  .continue/rules.md                      Continue.dev (concatenated)
  .continue/config.json                   Continue tool definitions (JSON)
  .github/copilot-instructions.md         GitHub Copilot master
  .github/instructions/qrl-*.instructions.md  Copilot per-skill
  .clinerules/qrl-*.md                    Cline
  AGENTS.md                               opencode / Aider / Codebuff /
                                          Zed / Hermes CLI — a cross-tool
                                          convention file
  CONVENTIONS.md                          Aider explicit (body only)
  agent-skills/openai/qrl-*.json          OpenAI Assistants function-calling
  agent-skills/langchain/qrl_tools.py     LangChain @tool decorators
  agent-skills/crewai/agents.yaml         CrewAI agent definitions
  agent-skills/crewai/tasks.yaml          CrewAI tasks
  agent-skills/autogen/agents.json        AutoGen agent configs
  agent-skills/omp/skills.json            OMP / OpenMemory / omnibus harness
  agent-skills/hermes/functions.json      Nous Hermes function-calling
  agent-skills/codebuff/knowledge.md      Codebuff (YC-backed harness)
  agent-skills/atomic/atomic_agents.py    Atomic Agents (pydantic schemas)
  agent-skills/crucible/challenges.yaml   Dreadnode Crucible (challenge-style)

Each exporter stays short — the canonical SKILL.md is the source of truth.
Re-run anytime after editing a SKILL.md; it overwrites outputs.
"""
import json
import os
import re
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
SKILL_DIR = REPO / '.claude' / 'skills'


# ---------- parse ------------------------------------------------------------

FRONTMATTER_RE = re.compile(r'^---\n(.*?)\n---\n(.*)$', re.DOTALL)


def _simple_yaml_load(text):
    """Minimal YAML loader — enough for our frontmatter shape (scalars,
    `|` block scalars, and `-` item lists). Avoids the PyYAML dep so the
    exporter runs on a bare Python install."""
    out = {}
    cur_key = None
    cur_list = None
    cur_block = None
    block_indent = 0
    for raw in text.splitlines():
        if cur_block is not None:
            if raw.startswith(' ' * block_indent) or raw == '':
                cur_block.append(raw[block_indent:] if raw else '')
                continue
            out[cur_key] = '\n'.join(cur_block).rstrip()
            cur_block = None
            cur_key = None
        if cur_list is not None:
            m = re.match(r'^\s*-\s+(.*)$', raw)
            if m:
                cur_list.append(m.group(1).strip())
                continue
            out[cur_key] = cur_list
            cur_list = None
            cur_key = None
        m = re.match(r'^([A-Za-z_]\w*):\s*(.*)$', raw)
        if m:
            k, v = m.group(1), m.group(2).strip()
            if v == '':
                cur_key = k
                cur_list = []
                cur_block = None
                continue
            if v == '|' or v == '>':
                cur_key = k
                cur_block = []
                block_indent = 2
                continue
            if v.startswith('"') and v.endswith('"'):
                v = v[1:-1]
            out[k] = v
    if cur_list is not None:
        out[cur_key] = cur_list
    if cur_block is not None:
        out[cur_key] = '\n'.join(cur_block).rstrip()
    return out


def load_skills():
    skills = []
    for d in sorted(SKILL_DIR.iterdir()):
        sk = d / 'SKILL.md'
        if not sk.exists():
            continue
        text = sk.read_text()
        m = FRONTMATTER_RE.match(text)
        if not m:
            print(f'  skip {d.name} — no frontmatter', file=sys.stderr)
            continue
        fm = _simple_yaml_load(m.group(1))
        body = m.group(2).strip()
        skills.append({
            'name': fm.get('name', d.name),
            'description': fm.get('description', ''),
            'when_to_use': fm.get('when_to_use', ''),
            'side_effects': fm.get('side_effects', ''),
            'inputs': fm.get('inputs', []) if isinstance(fm.get('inputs'), list) else [],
            'body': body,
            'path': sk,
        })
    return skills


# ---------- exporters --------------------------------------------------------

def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text if text.endswith('\n') else text + '\n')
    print(f'  wrote {path.relative_to(REPO)}')


def export_cursor(skills):
    for s in skills:
        globs = _guess_globs(s['name'])
        content = (
            f'---\n'
            f'description: "{s["description"]}"\n'
            f'globs: {json.dumps(globs)}\n'
            f'alwaysApply: false\n'
            f'---\n\n'
            f'# {s["name"]}\n\n'
            f'**When:** {s["when_to_use"]}\n\n'
            f'**Side effects:** {s["side_effects"]}\n\n'
            f'{s["body"]}\n'
        )
        write(REPO / '.cursor' / 'rules' / f'{s["name"]}.mdc', content)


def export_continue_rules(skills):
    parts = ['# QRL popup-node agent rules\n\nOne section per subsystem.\n']
    for s in skills:
        parts.append(
            f'\n## {s["name"]}\n\n'
            f'_{s["description"]}_\n\n'
            f'**When to invoke:** {s["when_to_use"]}\n\n'
            f'**Side effects:** {s["side_effects"]}\n\n'
            f'{s["body"]}\n'
        )
    write(REPO / '.continue' / 'rules.md', '\n'.join(parts))


def export_continue_config(skills):
    cfg = {
        'name': 'QRL popup-node',
        'version': '1.0.0',
        'schema': 'v1',
        'rules': [f'See .continue/rules.md §{s["name"]}' for s in skills],
        'tools': [{
            'name': s['name'],
            'description': s['description'],
            'parameters': _inputs_to_jsonschema(s['inputs']),
        } for s in skills],
    }
    write(REPO / '.continue' / 'config.json', json.dumps(cfg, indent=2))


def export_github_copilot(skills):
    # Master instruction file.
    master = '# GitHub Copilot — QRL popup-node\n\n'
    master += 'Per-skill instructions live under `.github/instructions/`. Copilot auto-picks the right one based on `applyTo` glob.\n\n## Skills\n\n'
    for s in skills:
        master += f'- **{s["name"]}** — {s["description"]}\n'
    write(REPO / '.github' / 'copilot-instructions.md', master)
    for s in skills:
        applyTo = ','.join(_guess_globs(s['name']))
        content = (
            f'---\n'
            f'applyTo: "{applyTo}"\n'
            f'---\n\n'
            f'# {s["name"]}\n\n'
            f'{s["description"]}\n\n'
            f'**When:** {s["when_to_use"]}\n\n'
            f'**Side effects:** {s["side_effects"]}\n\n'
            f'{s["body"]}\n'
        )
        write(REPO / '.github' / 'instructions' / f'{s["name"]}.instructions.md', content)


def export_cline(skills):
    for s in skills:
        content = (
            f'# {s["name"]}\n\n'
            f'{s["description"]}\n\n'
            f'**When to invoke:** {s["when_to_use"]}\n\n'
            f'**Side effects:** {s["side_effects"]}\n\n'
            f'{s["body"]}\n'
        )
        write(REPO / '.clinerules' / f'{s["name"]}.md', content)


def export_agents_md(skills):
    """AGENTS.md — the de-facto convention file respected by opencode, Aider,
    Codebuff (YC), Zed AI, Hermes CLI, and others. Short master file with
    a section per subsystem."""
    lines = [
        '# AGENTS.md',
        '',
        'Conventions file consumed by opencode, Aider, Codebuff, Zed AI, '
        'Hermes CLI, and other harnesses that honor the AGENTS.md convention.',
        '',
        'Each section is a skill — self-contained invocation reference for one subsystem.',
        '',
    ]
    for s in skills:
        lines.extend([
            '',
            f'## {s["name"]}',
            '',
            f'{s["description"]}',
            '',
            f'**When to invoke:** {s["when_to_use"]}',
            '',
            f'**Side effects:** {s["side_effects"]}',
            '',
            s['body'],
        ])
    write(REPO / 'AGENTS.md', '\n'.join(lines))


def export_aider_conventions(skills):
    """Aider explicitly loads CONVENTIONS.md if listed in .aider.conf.yml."""
    parts = ['# QRL popup-node — operator conventions for Aider\n']
    for s in skills:
        parts.append(f'\n## {s["name"]}\n\n{s["description"]}\n\n{s["body"]}\n')
    write(REPO / 'CONVENTIONS.md', '\n'.join(parts))

    # .aider.conf.yml pointing at CONVENTIONS.md
    cfg = (
        '# Aider config — points at CONVENTIONS.md for skill definitions.\n'
        'read:\n'
        '  - CONVENTIONS.md\n'
        '  - CLAUDE.md\n'
    )
    write(REPO / '.aider.conf.yml', cfg)


def export_openai_assistants(skills):
    for s in skills:
        schema = {
            'type': 'function',
            'function': {
                'name': s['name'].replace('-', '_'),
                'description': f'{s["description"]} When to use: {s["when_to_use"]}',
                'parameters': _inputs_to_jsonschema(s['inputs']),
            },
        }
        write(REPO / 'agent-skills' / 'openai' / f'{s["name"]}.json',
              json.dumps(schema, indent=2))


def export_langchain(skills):
    header = (
        '"""LangChain tools for QRL popup-node.\n\n'
        'Each @tool wraps one subsystem. Invocation produces a shell command or\n'
        'HTTP request. Agents can chain tools (e.g. configure → build → bring-up).\n'
        '\n'
        'Auto-generated from .claude/skills/qrl-*/SKILL.md by agent-skills/export.py.\n'
        '"""\n'
        'from __future__ import annotations\n'
        'from langchain_core.tools import tool\n'
        'from typing import Optional\n'
        '\n'
    )
    body_parts = []
    for s in skills:
        fn = s['name'].replace('-', '_')
        desc = f'{s["description"]} Side effects: {s["side_effects"]}'
        body_parts.append(
            f'@tool\n'
            f'def {fn}(args: Optional[str] = None) -> str:\n'
            f'    """{desc}\n'
            f'\n'
            f'    When to invoke: {s["when_to_use"]}\n'
            f'    """\n'
            f'    # Invocation — see .claude/skills/{s["name"]}/SKILL.md for the exact\n'
            f'    # CLI or HTTP call. This stub returns the skill\'s reference so the\n'
            f'    # calling agent can decide how to proceed.\n'
            f'    return "Run skill {s["name"]!r} per .claude/skills/{s["name"]}/SKILL.md"\n'
        )
    write(REPO / 'agent-skills' / 'langchain' / 'qrl_tools.py',
          header + '\n\n'.join(body_parts))


def export_crewai(skills):
    agents = {}
    tasks = {}
    for s in skills:
        aname = f'{s["name"]}_agent'
        tname = f'{s["name"]}_task'
        agents[aname] = {
            'role': f'QRL popup-node {s["name"]} operator',
            'goal': s['description'],
            'backstory': f'Specialist agent for the {s["name"]} subsystem of the QRL popup-node operator stack.',
            'allow_delegation': False,
            'verbose': True,
        }
        tasks[tname] = {
            'description': f'{s["description"]} When to invoke: {s["when_to_use"]}. '
                          f'Side effects: {s["side_effects"]}',
            'expected_output': f'The {s["name"]} operation completes successfully, '
                              f'with the verification step from .claude/skills/{s["name"]}/SKILL.md passing.',
            'agent': aname,
        }
    write(REPO / 'agent-skills' / 'crewai' / 'agents.yaml', _yaml_dump(agents))
    write(REPO / 'agent-skills' / 'crewai' / 'tasks.yaml', _yaml_dump(tasks))


def export_autogen(skills):
    cfg = {
        'agents': [{
            'name': s['name'],
            'description': s['description'],
            'system_message': (
                f'You are the {s["name"]} agent for the QRL popup-node operator stack. '
                f'{s["description"]} When to invoke: {s["when_to_use"]}. '
                f'Side effects: {s["side_effects"]}. '
                f'See .claude/skills/{s["name"]}/SKILL.md for the exact CLI/HTTP recipe.'
            ),
            'tools': [s['name'].replace('-', '_')],
        } for s in skills],
    }
    write(REPO / 'agent-skills' / 'autogen' / 'agents.json', json.dumps(cfg, indent=2))


def export_omp(skills):
    # "omp" — treat as a generic Open Model Protocol / omnibus skill registry.
    cfg = {
        'schema_version': '1.0',
        'skills': [{
            'id': s['name'],
            'description': s['description'],
            'when_to_use': s['when_to_use'],
            'side_effects': s['side_effects'],
            'inputs': s['inputs'],
            'skill_ref': f'.claude/skills/{s["name"]}/SKILL.md',
        } for s in skills],
    }
    write(REPO / 'agent-skills' / 'omp' / 'skills.json', json.dumps(cfg, indent=2))


def export_hermes(skills):
    # Nous Research Hermes function-calling format — OpenAI-adjacent but
    # often with a slightly different wrapper (explicit tool_choice, role=tool).
    funcs = [{
        'type': 'function',
        'function': {
            'name': s['name'].replace('-', '_'),
            'description': s['description'],
            'parameters': _inputs_to_jsonschema(s['inputs']),
        },
    } for s in skills]
    write(REPO / 'agent-skills' / 'hermes' / 'functions.json', json.dumps(funcs, indent=2))


def export_codebuff(skills):
    # Codebuff (prev Manicode) is a YC-backed coding harness. Honors AGENTS.md
    # AND a knowledge.md file. We export the master knowledge file; AGENTS.md
    # is already emitted separately.
    parts = [
        '# Codebuff knowledge — QRL popup-node',
        '',
        'Codebuff picks up this file automatically when working in the repo. '
        'Short master of every subsystem — each links to the canonical SKILL.md.',
        '',
    ]
    for s in skills:
        parts.append(
            f'## {s["name"]}\n\n'
            f'{s["description"]}\n\n'
            f'When: {s["when_to_use"]}\n\n'
            f'Side effects: {s["side_effects"]}\n\n'
            f'Canonical reference: `.claude/skills/{s["name"]}/SKILL.md`\n'
        )
    write(REPO / 'agent-skills' / 'codebuff' / 'knowledge.md', '\n'.join(parts))


def export_atomic(skills):
    # Atomic Agents — pydantic-schema-driven Python agents.
    header = (
        '"""Atomic Agents definitions for QRL popup-node.\n\n'
        'Each subsystem is an Agent with a pydantic Input/Output schema.\n'
        'Auto-generated by agent-skills/export.py.\n'
        '"""\n'
        'from pydantic import BaseModel, Field\n'
        'from typing import Optional\n'
        '\n'
    )
    parts = []
    for s in skills:
        cls = ''.join(w.capitalize() for w in s['name'].split('-'))
        parts.append(
            f'class {cls}Input(BaseModel):\n'
            f'    """Inputs for the {s["name"]} agent."""\n'
            f'    args: Optional[str] = Field(default=None, description={json.dumps(s["description"])})\n'
            f'\n'
            f'class {cls}Output(BaseModel):\n'
            f'    """Output from the {s["name"]} agent."""\n'
            f'    result: str = Field(description="Operation outcome; see .claude/skills/{s["name"]}/SKILL.md for success criteria.")\n'
            f'\n'
            f'{cls.upper()}_SYSTEM_PROMPT = {json.dumps(s["description"] + " When: " + s["when_to_use"])}\n'
        )
    write(REPO / 'agent-skills' / 'atomic' / 'atomic_agents.py', header + '\n\n'.join(parts))


def export_crucible(skills):
    # Dreadnode Crucible is a CTF-flavored harness — each skill as a "challenge"
    # entry with metadata + a success criterion.
    entries = []
    for s in skills:
        entries.append({
            'challenge': s['name'],
            'category': 'operator-skill',
            'description': s['description'],
            'trigger': s['when_to_use'],
            'side_effects': s['side_effects'],
            'success': f'The verification block in .claude/skills/{s["name"]}/SKILL.md passes.',
        })
    write(REPO / 'agent-skills' / 'crucible' / 'challenges.yaml', _yaml_dump({'challenges': entries}))


# ---------- helpers ----------------------------------------------------------

_GLOB_MAP = {
    'qrl-configure':        ['docker/configure.sh', 'docker/.env', 'docker/data/config/**'],
    'qrl-build':            ['docker/popup-node/Dockerfile.*', 'docker/docker-compose.yaml'],
    'qrl-bring-up':         ['docker/docker-compose*.yaml', 'docs/FIRST_RUN.md'],
    'qrl-tls':              ['docker/tls/**', 'scripts/*cert*.sh', 'scripts/chrome-pq.sh', 'docs/tls-strategy.md'],
    'qrl-wallet':           ['lib/keystore.js', 'lib/keygen.js', 'lib/sign.js', 'lib/wallet_store.js'],
    'qrl-staking':          ['status-server.js', 'dashboard-v2.html'],
    'qrl-validator':        ['status-server.js', 'dashboard-v2.html'],
    'qrl-release-signing':  ['docker/sign-images.sh', 'docker/verify-images.sh', 'docs/cnsa-hash-audit.md'],
    'qrl-snapshots':        ['docker/chain-snapshot.sh'],
    'qrl-variants':         ['qrl-2.0/variants/**', 'docker/docker-compose.rescue.yaml', 'docker/docker-compose.moscow-chill.yaml'],
    'qrl-chain-reset':      ['scripts/full-reset.sh', 'docs/FIRST_RUN.md'],
    'qrl-publish':          ['scripts/publish-sync.sh'],
    'qrl-compose-overlays': ['docker/docker-compose*.yaml'],
}


def _guess_globs(name):
    return _GLOB_MAP.get(name, ['**/*'])


def _inputs_to_jsonschema(inputs):
    """Parse the `inputs:` list from frontmatter into a JSONSchema object."""
    props = {}
    required = []
    for line in inputs:
        # Each line is "name — description" or "name (optional) — description"
        m = re.match(r'^([A-Za-z_]\w*)(?:\s*\(([^)]+)\))?\s*[—–-]\s*(.*)$', line)
        if not m:
            continue
        name, flags, desc = m.group(1), (m.group(2) or ''), m.group(3)
        props[name] = {'type': 'string', 'description': desc}
        if 'optional' not in flags.lower():
            required.append(name)
    return {
        'type': 'object',
        'properties': props,
        'required': required,
    }


def _yaml_dump(obj, indent=0):
    """Minimal YAML writer — handles dicts of dicts + lists of scalars/dicts
    for the shapes we produce. Avoids the PyYAML dependency."""
    out = []
    pad = '  ' * indent
    if isinstance(obj, dict):
        for k, v in obj.items():
            if isinstance(v, (dict, list)) and v:
                out.append(f'{pad}{k}:')
                out.append(_yaml_dump(v, indent + 1))
            else:
                out.append(f'{pad}{k}: {_yaml_scalar(v)}')
    elif isinstance(obj, list):
        for item in obj:
            if isinstance(item, dict):
                first = True
                for k, v in item.items():
                    prefix = f'{pad}- ' if first else f'{pad}  '
                    first = False
                    if isinstance(v, (dict, list)) and v:
                        out.append(f'{prefix}{k}:')
                        out.append(_yaml_dump(v, indent + 2))
                    else:
                        out.append(f'{prefix}{k}: {_yaml_scalar(v)}')
            else:
                out.append(f'{pad}- {_yaml_scalar(item)}')
    else:
        out.append(f'{pad}{_yaml_scalar(obj)}')
    return '\n'.join(out)


def _yaml_scalar(v):
    if v is None:
        return 'null'
    if isinstance(v, bool):
        return 'true' if v else 'false'
    if isinstance(v, (int, float)):
        return str(v)
    s = str(v)
    if '\n' in s or ':' in s or '#' in s or s.startswith(('-', '?', '!', '|', '>', '&', '*')):
        return json.dumps(s)
    return s


# ---------- entry point ------------------------------------------------------

EXPORTERS = [
    ('cursor',      export_cursor),
    ('continue-rules', export_continue_rules),
    ('continue-config', export_continue_config),
    ('github-copilot', export_github_copilot),
    ('cline',       export_cline),
    ('agents.md',   export_agents_md),
    ('aider',       export_aider_conventions),
    ('openai',      export_openai_assistants),
    ('langchain',   export_langchain),
    ('crewai',      export_crewai),
    ('autogen',     export_autogen),
    ('omp',         export_omp),
    ('hermes',      export_hermes),
    ('codebuff',    export_codebuff),
    ('atomic',      export_atomic),
    ('crucible',    export_crucible),
]


def main():
    skills = load_skills()
    print(f'loaded {len(skills)} skills from {SKILL_DIR.relative_to(REPO)}')
    for name, fn in EXPORTERS:
        print(f'[{name}]')
        fn(skills)
    print()
    print('done. Re-run anytime after editing a SKILL.md.')


if __name__ == '__main__':
    main()
