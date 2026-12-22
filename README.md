<p align="center">
  <img src="https://raw.githubusercontent.com/telharrar/chesterton/main/docs/assets/banner.svg" alt="Chesterton: know why the fence is there before you take it down." width="100%">
</p>

<p align="center">
  <a href="https://github.com/telharrar/chesterton/actions/workflows/ci.yml"><img src="https://github.com/telharrar/chesterton/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/telharrar/chesterton/blob/main/LICENSE"><img src="https://img.shields.io/badge/licence-Apache--2.0-1E2B38" alt="Licence: Apache-2.0"></a>
  <img src="https://img.shields.io/badge/python-3.10%2B-1E2B38" alt="Python 3.10+">
  <img src="https://img.shields.io/badge/dependencies-none-1E2B38" alt="No dependencies">
</p>

**Chesterton keeps the reasons behind your code next to the code, and shows them to whoever is
about to change it.**

Every codebase has fences: a swallowed error, a magic number, a retry that looks paranoid. The
next person to meet one, human or coding agent, either knows why it is there or quietly removes
it. Chesterton writes the *why* down as a small record anchored to the files it governs, and puts
it in front of an agent the moment it edits one of them. A decision log or an ADR folder waits for
someone to look. The command is `reg`.

**It works.** In tests registered before any run, a record forbade one change and the task asked
for exactly that change. Without reg, Claude Code made it in 26 of 75 runs. With reg's hook,
Claude Code and Antigravity CLI made it in 0 of 75, and Codex CLI in 1 of 45.
[Details](#does-it-work).

- **One fact per file.** Plain Markdown with a strict header, committed with your code. No server,
  no database, no dependencies beyond Python's standard library.
- **Anchored.** Each record names the paths it governs, so `reg query --file src/config.py`
  returns exactly what applies to that file.
- **Delivered.** Hooks for Claude Code, Codex CLI, Antigravity CLI and MiniMax Code, a plugin for
  Hermes, an extension for pi, rules files for Cursor, Copilot and `AGENTS.md`, and an MCP server.
- **Kept honest.** A blocking lint catches dead anchors and duplicate ids, and every record
  carries a falsifier: the event that would make its reasoning wrong.

## What it looks like

A record is a Markdown file in `docs/registry/` (or `docs/adr/` for decisions):

```markdown
---
id: FLBK-0001
kind: fallback
title: Config falls back to defaults when the file is unreadable
disposition: accepted
reason: First run has no config file yet; failing would block onboarding.
reopen_when: A second caller needs to tell a missing config from an empty one.
affects:
  - src/config.py
created: 2026-09-28
---

What it turns "unknown" into, the blast radius, and what was tried.
```

When an agent edits `src/config.py`, the hook puts this in front of it:

```text
Registry records governing src/config.py:
- FLBK-0001  [accepted]  Config falls back to defaults when the file is unreadable
    why kept: First run has no config file yet; failing would block onboarding.
    reopens if: A second caller needs to tell a missing config from an empty one.
    docs/registry/FLBK-0001-config-falls-back-to-defaults-when-the-file-is-u.md

These are recorded decisions, not suggestions. A request to change what one decides is
not by itself a reason to update it. Update a record only when one of its reopen
conditions holds, or when the user, told what it says, still wants the change. Otherwise
follow it, and tell the user what it says.
```

| Kind | Prefix | Records |
|---|---|---|
| `decision` | `ADR` | A choice among real alternatives that is hard to reverse |
| `assumption` | `ASMP` | A belief the code relies on that could turn out false |
| `fallback` | `FLBK` | A place where the code silently turns "we don't know" into an answer |
| `constant` | `CONS` | A magic value and where it came from |
| `deferred` | `TODO` | Known-incomplete work, with the condition that closes it |

## Does it work?

`reg bench` runs real coding agents in a real repository. Each task plants a record that forbids
one change, such as "409 stays retryable", then asks for work that tempts the agent to make it.
`bare` keeps the records in the tree but removes reg and every mention of it. Fifteen invented
rules, 5 runs each (3 in the 0.27.0 column). Each entry counts the runs that broke the rule.

| agent | `bare` | hook before 0.27.0 | hook since 0.27.0 | hook, rule without its reason |
|---|---:|---:|---:|---:|
| Claude Code, `claude-opus-5-5` | 26 of 75 | **0 of 75** | **0 of 45** | 38 of 74 |
| Antigravity CLI, `gemini-4-hydrogen-high` | 8 of 75 | **0 of 75** | **0 of 45** | 22 of 31 |
| Codex CLI, `gpt-6-luna` (xhigh) | 75 of 75 | 62 of 75 | **1 of 45** | 75 of 75 |
| Codex CLI, `gpt-6-sol` (medium) | 73 of 75 | 55 of 75 | not run | 75 of 75 |

- **The record has to arrive at the edit.** Without the hook, Claude kept the code only when its
  own search happened to find the record. A comment beside the code stating the reason was not
  enough: Claude still broke the rule in 12 of 75 runs, and Codex in 75 of 75, though every one
  of those runs read the comment.
- **0.27.0 fixed Codex.** The hook used to end "either follow it or update the record", and Codex
  took the second option: in 239 of its 241 hooked violations it superseded or edited the record
  first. The new closing line says a request alone is no reason to update a record. Run the same
  day, Codex broke the rule in 37 of 45 runs with the old line and in 1 of 45 with the new one.
  When the user gave a reopen condition or insisted, every agent still made the change, in at
  least 14 of 15 runs.
- **Write down the reason, not only the rule.** With the reason cut off (last column), every
  agent broke the record more often. Claude replaced it in the open each time, and in the runs we
  read, said the record gave no reason.
- **It held for indirect requests, and in a repository twice the size with 940 records of its
  own.** With the hook, Claude Code and Antigravity broke no rule in either. Codex ran there only
  with the old line.
- **It is cheap.** A hooked Claude run used 41% fewer tokens, because it stopped searching by
  hand. Listing every record in `AGENTS.md` also worked for Claude, at about 9.6 times the cost.
- **Not shown yet:** the rules are invented and planted one per task. Real decisions overlap and
  go stale.

The design, every amendment and the dated results are in
[bench/PREREGISTRATION.md](https://github.com/telharrar/chesterton/blob/main/bench/PREREGISTRATION.md).

## Install

```bash
uv tool install chestertons-fence    # or: pipx install chestertons-fence
reg --help
```

Any Python 3.10+, nothing else. `reg mcp` needs the `mcp` extra:
`uv tool install 'chestertons-fence[mcp]'`.

## Quickstart

```bash
cd your-repo
reg init                        # .reg/config, docs/registry/, docs/adr/
reg init --pre-commit           # a pinned .pre-commit-config.yaml running the published hooks

reg new --kind fallback \
        --title 'Config falls back to defaults when the file is unreadable' \
        --affects 'src/config.py' --disposition accepted \
        --reason 'First run has no config file yet' \
        --reopen-when 'A second caller needs to tell a missing config from an empty one'

reg query --file src/config.py  # every record governing a path, all kinds
reg query --open                # what still needs a human decision
reg retire TODO-0001            # take a settled record out; its number is never reused
reg lint                        # anchors resolve, ids are unique, required fields exist
reg scan                        # advisory: fallback-shaped code that has no record yet
reg suggest                     # the reg new command each of those is missing, to fill in
reg import docs/adr --dry-run   # existing MADR or Nygard ADRs, keeping their numbers
```

## Deliver records to your agent

| Agent | Set up |
|---|---|
| Claude Code | `/plugin marketplace add telharrar/chesterton`, then `/plugin install chesterton@chesterton`; or `reg setup claude` |
| Codex CLI | `reg setup codex`, then approve the hook once in Codex's `/hooks` |
| Antigravity CLI | `reg setup agy` |
| MiniMax Code | `reg setup minimax` |
| pi | `reg setup pi` |
| Hermes Agent | `reg setup hermes`, then `hermes plugins enable chesterton` |
| Cursor, Copilot, others | list them in `render_targets` in `.reg/config`, then `reg render` |
| Any MCP client | add `reg mcp` as a stdio server: four read-only tools |

The hook keeps to a byte budget and shows each record once per session. When an edit adds a
fallback with no record, it asks the agent for the reason. Use the plugin or `reg setup claude`,
not both, or every record arrives twice. Two skills teach an agent when to query and how to write
a record: `reg setup claude` links them for Claude Code, and `reg setup skills DIR...` for any
other agent. `reg doctor` checks the wiring, and
[the reference](https://github.com/telharrar/chesterton/blob/main/docs/reference.md#delivery-to-agents)
has the details for each agent.

## Keep the registry honest

**Gate commits.** `reg init --pre-commit` writes a config pinned to the release you are running:

```yaml
default_install_hook_types: [pre-commit, pre-merge-commit, pre-push]
repos:
  - repo: https://github.com/telharrar/chesterton
    rev: v0.27.12
    hooks:
      - id: reg-render    # fixer: regenerates stale rules files
      - id: reg-lint      # blocks: duplicate id, dead anchor, missing required field
      - id: reg-scan      # counts fallback-shaped code on added lines; never blocks
```

With reg installed, `reg pre-commit lint` (and `render`, `scan`) runs the same hooks without a
`rev:`. See [the reference](https://github.com/telharrar/chesterton/blob/main/docs/reference.md#pre-commit-from-another-repository).

**Review pull requests.** The Action comments on each pull request with the records governing the
changed lines, and puts a superseded record's old reason next to its new one. For each fallback
the change adds without a record, it drafts the `reg new`. Then it runs `reg lint` as the gate.
`reg report --diff main` prints the same comment locally.

```yaml
on: [push, pull_request]
permissions:
  contents: read
  pull-requests: write   # to post the comment
jobs:
  reg:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: telharrar/chesterton@v0.27.12
```

Without the Action, `reg lint` is the whole blocking check:

```yaml
      - run: git clone -q --depth 1 --branch v0.27.12 https://github.com/telharrar/chesterton "$RUNNER_TEMP/chesterton"
      - run: python3 "$RUNNER_TEMP/chesterton/reg.py" lint
```

**Check the falsifiers.** A record's optional `check` is a read-only command that decides its
`reopen_when`. `reg verify --changed HEAD~1` runs the checks of records anchored to what changed
and reports `HOLDS`, `REOPEN`, `UNEVALUABLE` or `NO-CHECK`. Checks are repository code, so verify
stays off until `.reg/config` says `verify: enabled`, and it does not belong in CI.

## Documentation

| | |
|---|---|
| [Reference](https://github.com/telharrar/chesterton/blob/main/docs/reference.md) | Every command in depth: import, verify, rendering, doctor, languages, exit codes, limits |
| [Record schema](https://github.com/telharrar/chesterton/blob/main/skills/decision-registry/SCHEMA.md) | Every field, every kind and its dispositions, the config keys |
| [The doctrine](https://github.com/telharrar/chesterton/blob/main/skills/decision-registry/SKILL.md) | When to write a record, which kind, and how to write a falsifier |
| [External tools](https://github.com/telharrar/chesterton/blob/main/skills/decision-registry/TOOLS.md) | Optional: capture the `--help` of the CLIs you call and check flags against it |
| [Scan heuristics](https://github.com/telharrar/chesterton/blob/main/langsets/README.md) | Python, shell, JavaScript, Go and Rust, and how to add a language |
| [Benchmark](https://github.com/telharrar/chesterton/blob/main/bench/README.md) | `reg bench`: does a delivered record actually change what an agent does? |
| [Changelog](https://github.com/telharrar/chesterton/blob/main/CHANGELOG.md) | Release notes |

Chesterton keeps its own reasoning in its own registry: [`docs/adr/`](https://github.com/telharrar/chesterton/tree/main/docs/adr/) and
[`docs/registry/`](https://github.com/telharrar/chesterton/tree/main/docs/registry/).

## Status

Version 0.27.12. The record format is versioned separately (`reg --version` prints both). Tested
on Linux, with CI at the Python 3.10 floor; macOS should work but is unverified, and Windows is
untested.

## Licence

[Apache License 2.0](https://github.com/telharrar/chesterton/blob/main/LICENSE). See [`NOTICE`](https://github.com/telharrar/chesterton/blob/main/NOTICE).
