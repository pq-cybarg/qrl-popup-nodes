---
name: qrl-publish
description: Sync the publication-eligible subset of the repo to pq-cybarg/qrl-popup-nodes on GitHub. Scrubs identifying strings (OS usernames, maintainer names, pre-RC1 OPSEC-leak genesis alloc). Opsec audit refuses to push on leak. Maintainer-only tool.
when_to_use: Shipping a new version to the public remote after local commits land. Dry-run audit before a sensitive release. NOT called by regular operators — this is maintainer scope.
side_effects: write — clones pq-cybarg/qrl-popup-nodes to /tmp/qrl-popup-publish-TIMESTAMP, rsyncs a subset, scrubs text files, runs opsec audit, commits + pushes to origin main. Refuses with exit 1 if any pattern in BASE_PATTERNS appears in a text file after scrub.
inputs:
  - -m <message> — commit message (default: `sync: <local HEAD subject>`)
  - --dry-run — scrub + audit without pushing
  - --amend — rewrite the last public commit
  - QRL_PUBLISH_EXTRA_PATTERNS (env) — space-separated extra scrub patterns beyond the baseline
---

# qrl-publish

```sh
bash scripts/publish-sync.sh -m "staking + wallet + publish-sync: real on-chain path end to end"
bash scripts/publish-sync.sh --dry-run
QRL_PUBLISH_EXTRA_PATTERNS="my-opsec-string other-pattern" bash scripts/publish-sync.sh -m "..."
```

## Phases

1. **sandbox** — fresh git clone of https://github.com/pq-cybarg/qrl-popup-nodes.git to `/tmp/qrl-popup-publish-<ts>/`
2. **sync** — rsync the publication subset: dashboard-v2.html, status-server.js, docker/, docs/, wiki/, scripts/ (minus publish-sync.sh), patches/, qrl-2.0/{variants,configs,tools}, README.md, CLAUDE.md, LICENSE
3. **scrub** — sed-replace `<operator-name>`/`<maintainer-name>`/`<maintainer-surname>`/`forrest`/`shooster`/`/Users/<operator-name>`/`/Users/forrest`/`<redacted@example.com>` + OPSEC genesis alloc <operator-genesis-alloc> → neutral tokens. Preserves `pq-cybarg` + bare `cybarg`.
4. **audit** — find+grep every text file for BASE_PATTERNS (<operator-name>, <maintainer-name>, <maintainer-surname>, forrest, shooster, /Users/<operator-name>, /Users/forrest, <scrubbed-genesis>) + any QRL_PUBLISH_EXTRA_PATTERNS. Exit 1 on hit.
5. **commit** — author pinned to `pq-cybarg <resistant@tuta.com>`, GPG off.
6. **push** — git push origin main.

## Audit robustness

`set +e +o pipefail` locally scoped around the audit loop — grep's exit 1 on no-match doesn't short-circuit the whole script (previously manifested as exit 144 with only "scrubbing..." in output). git commit output is captured instead of piped so failures are logged.

## Verify

```sh
# Dry-run proves the scrub audit + patch content without pushing.
bash scripts/publish-sync.sh --dry-run -m "test"
# Expect: [publish] opsec audit: CLEAN ✓ then exit 0 without a push.

# Post-publish verify.
gh api repos/pq-cybarg/qrl-popup-nodes/commits --jq '.[0].sha + " " + .[0].commit.message' | head -1
```
