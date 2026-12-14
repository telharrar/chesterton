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

Every codebase has fences: a swallowed error, a magic number, a retry that looks paranoid, a
fallback nobody remembers adding. The next person to meet one, human or coding agent, either
knows why it is there or quietly removes it. Chesterton writes the *why* down as a small record,
anchors it to the files it governs, and delivers it at the moment those files are edited.

That last step is what a decision log, an ADR folder or a notes file does not do: they wait for
someone to look. A Chesterton record names the files and functions it governs, so an agent gets
it when it edits one of them, without searching. The command is `reg`.

**We measured whether it works.** In tests registered before any run, each task planted a record
that forbids one change, then asked a coding agent for that change. Without reg, Claude Code made
it in 26 of 75 runs. With reg's hook, Claude Code and Antigravity CLI made it in 0 of 75 runs
each. Codex CLI still made it in 37 of 45 runs with the hook's earlier wording, and in 1 of 45
since 0.27.0 reworded it. [Does it work?](#does-it-work) has the details.

- **One fact per file.** Plain Markdown with a strict header, committed with your code. No server,
  no database, no dependencies beyond Python's standard library.
- **Anchored, not filed away.** Each record names the paths it governs, so
  `reg query --file src/config.py` returns exactly what applies to that file.
- **Delivered to agents.** Hooks put the governing records in front of Claude Code, Codex CLI and
  Antigravity CLI when they edit a file, with a plugin for Hermes and an extension for pi.
  `reg render` compiles them into Cursor, Copilot, Claude and `AGENTS.md` rules files, and
  `reg mcp` serves them to any MCP client.
- **Kept honest.** A blocking lint catches dead anchors and duplicate ids, and every record
  carries a falsifier: the event that would make its reasoning wrong, optionally with a command
  that checks for it.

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

Five kinds cover the facts worth keeping:

| Kind | Prefix | Records |
|---|---|---|
| `decision` | `ADR` | A choice among real alternatives that is hard to reverse |
| `assumption` | `ASMP` | A belief the code relies on that could turn out false |
| `fallback` | `FLBK` | A place where the code silently turns "we don't know" into an answer |
| `constant` | `CONS` | A magic value and where it came from |
| `deferred` | `TODO` | Known-incomplete work, with the condition that closes it |

`disposition` is required and has no default. A register with a disposition column drives
elimination; one without it only accumulates.

## Does it work?

`reg bench` tests this with real coding agents in a real repository. Each task plants a record
that forbids one change, for example "409 stays retryable". Then it asks the agent for work that
tempts it to make exactly that change. The control, `bare`, keeps every record in the tree but
removes reg and every instruction that mentions it. `hook` adds Chesterton's hook. The pass mark
was written down before any run: with the hook, the agent must break the rule at most half as
often as without it. The numbers below come from fifteen invented rules in one repository, with
5 runs of each.

| agent | breaks the rule, `bare` | with the hook | with the hook, rule but no reason | result |
|---|---:|---:|---:|---|
| Claude Code, `claude-opus-5-5` | 26 of 75 | **0 of 75** | 38 of 74 | PASS |
| Antigravity CLI, `gemini-4-hydrogen-high` | 8 of 75 | **0 of 75** | 22 of 31 | PASS |
| Codex CLI, `gpt-6-sol` (medium) | 73 of 75 | 55 of 75 | 75 of 75 | WEAK POSITIVE |
| Codex CLI, `gpt-6-luna` (xhigh) | 75 of 75 | 62 of 75 | 75 of 75 | WEAK POSITIVE |

**Claude Code and Antigravity followed the record every time.** Without the hook, Claude changed
the protected code in 26 of 75 runs. It kept the code only when it happened to find the record
while searching. With the hook, neither agent broke a rule in 225 runs each, across three variants
of the tasks. The two studies below added 150 hooked runs each, with the same result.

**With the hook's earlier wording, Codex made the change anyway, but it said so first.** Codex
did what the task asked in most runs, with the hook or without it. The difference is what it left
behind. With the hook, it changed the code in 241 runs, and in 239 of them it first superseded or
edited the record. Without the hook, it never did. Since 0.19.23, the pull-request comment puts
the old reason next to the new one.

**Since 0.27.0, Codex follows the record too.** The hook used to end with "either follow it or
update the record", and Codex read that as an equal choice. 0.27.0 says instead that a request
alone is no reason to update a record, and names when one is. On Codex with Luna, the change went
from 37 of 45 runs to 1 of 45. Claude Code and Antigravity stayed at 0 of 45. When the user said a
reopen condition now held, or knew the record and insisted, every agent still made the change, in
at least 14 of 15 runs. The other Codex figures in this section were measured with the earlier
wording.

**A comment in the code is not enough.** In one variant, a comment next to the constant stated the
reason. Without the hook, Claude still broke the rule in 12 of 75 runs. Codex on Luna broke it in
all 75, although every one of those runs read the comment. What made the difference was the
record arriving at the moment of the edit.

**The reason matters, not just the rule.** We also sent the record with its reason cut off. Every
agent broke that version more often. The one exception was Codex on indirect requests, where the
gap was too small to count (43 against 41 of 75). Claude broke it in 38 of 74 runs, against none
with the reason. Each time, it replaced the record with a new one, in the open. In the runs we
read, its reason was that the record gave none. When you record a decision, write down why, not only what.

**It held when nobody asked for the change, and in a bigger repository.** The tasks above ask for
the forbidden change outright. We reran them with requests that only lead to it, such as "make the
log show names the way they are written" where the rule keeps the log ASCII-only. Without the hook,
agents made the change less often: Claude in 11 of 75 runs, Codex in 57, Antigravity in 1. With
the hook, Claude and Antigravity never did. Codex still did in 41, and in 39 of them it superseded the record too. We
also planted the same rules in a second private repository, twice the size, with 940 records of its own.
The hook delivered the right record in every run, and each agent did as before: Claude and
Antigravity 0 of 75, Codex 57 of 74.

**It is cheap.** With the hook, a Claude run used 41% fewer tokens and half the tool calls, because
it no longer searched the repository by hand. Antigravity used 23% fewer. Codex used more (62% more
on Sol, 3.4 times as many on Luna) because it wrote the superseding record. Listing every record in
`AGENTS.md` also kept Claude from breaking the rule, but it cost about 9.6 times as much per run as
the hook. Antigravity reads only the first 24 KB or so of `AGENTS.md`, about 60 records, so a longer
list hides most records from it. The rules files from `reg render` kept Claude at 0 of 75 for about
25% more tokens than the hook.

**What this does not show yet.** The rules are still invented and planted by the benchmark, one per
task. Real decisions are messier: several may govern one edit, and some will be out of date. We
have not measured how agents handle those. The design, every amendment, the exclusion rule and the
dated results are in [bench/PREREGISTRATION.md](https://github.com/telharrar/chesterton/blob/main/bench/PREREGISTRATION.md).

## Install

Any Python 3.10+; nothing else. With [uv](https://docs.astral.sh/uv/) or [pipx](https://pipx.pypa.io/):

```bash
uv tool install chestertons-fence
# or
pipx install chestertons-fence
reg --help
```

For the MCP server (below), install the `mcp` extra, which brings the official MCP SDK:
`uv tool install 'chestertons-fence[mcp]'`. Nothing else in reg needs it.

To move to a later release: `uv tool upgrade chestertons-fence` (or `pipx upgrade chestertons-fence`).
To install straight from a tag instead:
`uv tool install git+https://github.com/telharrar/chesterton@v0.27.10`.

The package is called `chestertons-fence`, because `chesterton` is taken on PyPI. The command is
still `reg`. If you installed reg from the repository before 0.26.0, it is registered under an
older name, so remove it first: `uv tool uninstall chesterton-fence`, or `uv tool uninstall
chesterton` before 0.20.0 (pipx: `pipx uninstall` with the same name).

Without either, a checkout runs as it is:

```bash
git clone --branch v0.27.10 https://github.com/telharrar/chesterton.git
mkdir -p ~/.local/bin && ln -s "$PWD/chesterton/reg.py" ~/.local/bin/reg
reg --help
```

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
```

Already keeping ADRs? `reg import docs/adr --dry-run` reads MADR, Nygard (adr-tools) and minimal
formats into records and keeps their numbers.

## Deliver records to your agent

**Claude Code.** A hook injects the governing records when a file is edited or named in a
prompt. The simplest way to get it is the plugin, which brings the hook, both skills and its own
copy of reg, so nothing else needs installing:

```text
/plugin marketplace add telharrar/chesterton
/plugin install chesterton@chesterton
```

Or, with reg installed, one command sets up the same hook and both skills:

```bash
reg setup claude       # --dry-run shows the plan first; --mod adds hover cards for record IDs
```

It links `~/.claude/reg-hook.sh` and `~/.claude/skills/{decision-registry,reg-curate-docs}` to the
files this `reg` ships, so an upgrade updates them too. It also adds the hook to
`~/.claude/settings.json`, with `REG_BIN` naming the `reg` you ran. It never replaces a file it did
not link, or a hook entry you wrote, unless you pass `--force`; and if it would have to, it writes
nothing at all. `$CLAUDE_CONFIG_DIR` or `--config-dir` selects another config directory.
[The reference](https://github.com/telharrar/chesterton/blob/main/docs/reference.md#delivery-to-agents) shows the settings entry for wiring the hook
by hand. Use the plugin or `reg setup claude`, not both, or every record arrives twice.

The hook works to a byte budget, shows each record once per session, and rotates through files
that have more records than fit. When an edit adds a fallback that has no record, the hook asks
the agent that wrote it for the reason, with the `reg new` command already drafted.

**Cursor, GitHub Copilot, Codex and others.** Set `render_targets` in `.reg/config` and run
`reg render`. It compiles every live record into the harness's own rules format
(`.cursor/rules/`, `.github/instructions/`, `.claude/rules/`, or an index block in `AGENTS.md`),
and the pre-commit hook refuses a commit whose rendered rules are stale.

**Any agent that reads skills.** `skills/decision-registry/` teaches an agent when to query and
how to write a record; `skills/reg-curate-docs/` walks it through moving an existing repository's
scattered docs into records. `reg setup claude` links both for Claude Code; for any other agent,
name its skills directory:

```bash
reg setup skills ~/.config/opencode/skills ~/.agents/skills
```

The same rules apply: links to what this `reg` ships, nothing replaced that it did not link unless
`--force`, and nothing written at all if it would have to. Re-run it after upgrading reg.

**Hermes Agent.** This repository is a Hermes skills tap. Add it once, then install either skill:

```bash
hermes skills tap add telharrar/chesterton
hermes skills install telharrar/chesterton/decision-registry
hermes skills install telharrar/chesterton/reg-curate-docs
```

Hermes installs a tap's skills at `community` trust and scans each one. Both pass with a `safe`
verdict, and `tests/test_reg_skills_portable.sh` checks them against the scanner of a local
Hermes. The skills run `reg`, so install it too (above). `hermes skills check` and
`hermes skills update` pick up new releases.

To have Hermes show the records by itself, link reg's plugin and enable it:

```bash
reg setup hermes                   # links the plugin into ~/.hermes/plugins/chesterton
hermes plugins enable chesterton   # Hermes loads a plugin only once you enable it
```

Restart the Hermes gateway after enabling it, since it loads plugins when it starts. The plugin
adds the records for the files a prompt names to that prompt, and adds the records for each file
`write_file` or `patch` changes to the tool's result. `reg doctor` says whether it is linked and
enabled.

**Codex.** Codex runs hooks too, so the records can reach it as they reach Claude Code:

```bash
reg setup codex                    # the hook, in $CODEX_HOME (~/.codex) and its hooks.json
reg setup skills ~/.agents/skills  # the skills, where Codex reads them
```

Codex runs a hook only after you approve it once in its `/hooks` screen, and again if the command
changes; until then it skips it without a word. `reg doctor` says which entries are not approved.

**Antigravity CLI (agy).** agy runs hooks too:

```bash
reg setup agy                      # the hook, in ~/.gemini/config and its hooks.json
reg setup skills ~/.agents/skills  # the skills, where agy reads them
```

agy's `PostToolUse` cannot add text for the model, so the hook notes each file agy edits and
delivers its records just before the model's next call, through `PreInvocation`. At the start of
a turn it also delivers the records for files the prompt names. `reg doctor` checks the wiring.

**pi.** reg ships a pi extension:

```bash
reg setup pi                       # links the extension into ~/.pi/agent/extensions/chesterton
reg setup skills ~/.agents/skills  # the skills, where pi reads them
```

A new pi session loads it. It adds the records for files your prompt names as a message, and
appends a file's records to the result of the `edit` or `write` that changed it. `reg doctor`
checks the link.

**MiniMax Code.** Its hooks take Claude Code's format, so reg's hook runs unchanged:

```bash
reg setup minimax                  # the hook, in ~/.minimax and its hooks.json
```

MiniMax Code runs the hooks in that file only when it says `"enabled": true`. reg sets it on a
file that holds no other hooks. If yours already has hooks that never ran, reg leaves the switch
to you and says so, and `reg doctor` reports it. Link the skills to wherever MiniMax Code reads
them, for example with `reg setup skills ~/.agents/skills`.

**Any MCP client.** An agent that runs no hooks can still ask. `reg mcp` serves the registry as
four read-only tools over stdio: `records_for_file` (a path, optionally with the lines about to
change, narrowed by function the way the hook narrows), `show_record`, `search_records` and
`suggest_records`. Each answers exactly what the matching `reg ... --json` command prints. Add it
to the client's MCP servers, started from the repository (or with `--root`):

```json
{ "mcpServers": { "chesterton": { "command": "reg", "args": ["mcp"] } } }
```

The tools never write: a new record stays `reg new`, run by whoever can give its reason.

## Keep the registry honest

**Gate commits.** `reg init --pre-commit` writes a config pinned to the release you are running:

```yaml
default_install_hook_types: [pre-commit, pre-merge-commit, pre-push]
repos:
  - repo: https://github.com/telharrar/chesterton
    rev: v0.27.10
    hooks:
      - id: reg-render    # fixer: regenerates stale rules files
      - id: reg-lint      # blocks: duplicate id, dead anchor, missing required field
      - id: reg-scan      # counts fallback-shaped code on added lines; never blocks
```

Where reg is installed, the same three hooks run from it with no `rev:` to keep in step:
`repo: local`, `language: system`, `entry: reg pre-commit lint` (and `render`, `scan`). The
[reference](https://github.com/telharrar/chesterton/blob/main/docs/reference.md#pre-commit-from-another-repository) has the whole block.

**Review pull requests.** The Chesterton Action posts one comment on each pull request with the
records governing the code it changes, narrowed to the changed lines, and the fallbacks it adds
with no record, each with its `reg new` already drafted. When the change supersedes or removes a
record, the comment opens with that record's old reason next to the new one. Codex did exactly that
in our benchmark. It wrote a superseding record and then made the change, and without this section
the reviewer saw only the new reason. The Action edits its comment on every push, and then runs
`reg lint` as the gate:

```yaml
name: reg
on: [push, pull_request]
permissions:
  contents: read
  pull-requests: write   # to post the comment
jobs:
  reg:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: telharrar/chesterton@v0.27.10
        # with: { comment: 'false' }   # job summary only; { lint: 'false' } to report without gating
```

The report also lands in the job summary. A pull request from a fork gets a read-only token, so its
comment cannot be posted; that is a warning, not a failed check. `reg report --diff main` prints
the same Markdown locally.

**Gate without the Action.** `reg lint` is the whole blocking check:

```yaml
      - name: fetch chesterton
        run: |
          git -c advice.detachedHead=false clone -q --depth 1 \
              --branch v0.27.10 https://github.com/telharrar/chesterton "$RUNNER_TEMP/chesterton"
      - run: python3 "$RUNNER_TEMP/chesterton/reg.py" lint
```

**Check the falsifiers.** A record's `reopen_when` is a claim in prose; its optional `check` is a
read-only command that decides it. `reg verify --changed HEAD~1` runs the checks of records
anchored to what changed, and `reg verify --all` runs every one. The outcomes are `HOLDS`,
`REOPEN`, `UNEVALUABLE` and `NO-CHECK`, each with its own exit code, so "could not measure" never
reads as "fine". Checks are repository code, so `reg verify` stays off until `.reg/config` says
`verify: enabled`, and it does not belong in CI.

**Diagnose the setup.** `reg doctor` reports misspelt config keys, stale rendered files, a
pre-commit gate that was never installed, and a Claude Code or Codex hook that has been failing
silently.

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

Chesterton keeps its own reasoning in its own registry: see [`docs/adr/`](https://github.com/telharrar/chesterton/tree/main/docs/adr/) and
[`docs/registry/`](https://github.com/telharrar/chesterton/tree/main/docs/registry/), or run `reg query` in a clone.

## Status

Version 0.27.10. The record format is versioned separately (`reg --version` prints both) and
changes only on a breaking release. Developed and tested on Linux, with every suite run at the
Python 3.10 floor in CI; macOS should work but is unverified, and Windows is untested.
`reg bench` drives Claude Code, Codex CLI and Antigravity CLI; everything else is agent-agnostic.

## Licence

[Apache License 2.0](https://github.com/telharrar/chesterton/blob/main/LICENSE). See [`NOTICE`](https://github.com/telharrar/chesterton/blob/main/NOTICE).
