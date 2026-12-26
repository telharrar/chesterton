# Reference

The README covers what Chesterton is and how to start. This page is the manual: every command
in depth, the reasoning behind the sharp edges, and the limits worth knowing.

Records are Markdown with a strict YAML-subset header; every field and kind is in
[`skills/decision-registry/SCHEMA.md`](../skills/decision-registry/SCHEMA.md), and the doctrine for
writing them in [`SKILL.md`](../skills/decision-registry/SKILL.md) beside it.

## Layout

`reg.py` and `reglib/` are the CLI, `hooks/` the pre-commit hooks it publishes, `skills/` the agent
skills, `integrations/claude/` the Claude Code hook, `langsets/` the scan heuristics, `toolsets/`
the `reg tool discover` defaults, `patterns/` the global pattern library and `bench/` the behaviour
benchmark's tasks.

## Command tour

```bash
cd your-repo
reg init                      # .reg/config, docs/registry/, docs/adr/
reg init --pre-commit         # a .pre-commit-config.yaml running the three published hooks, pinned (prints it if one exists)
reg pre-commit lint           # run a published hook with this reg (lint, render, scan); for `language: system`
reg setup codex               # reg's hook in Codex's hooks.json (approve it once in Codex's /hooks)
reg setup agy                 # reg's hook in Antigravity CLI's hooks.json (~/.gemini/config)
reg setup hermes              # reg's Hermes plugin in ~/.hermes/plugins (then: hermes plugins enable chesterton)
reg setup pi                  # reg's pi extension in ~/.pi/agent/extensions
reg setup minimax             # reg's hook in MiniMax Code's hooks.json (~/.minimax)
reg new --kind fallback --title 'config falls back to defaults when the file is unreadable' \
        --disposition accepted --affects 'src/config.py' \
        --reason 'first run has no file yet' --reopen-when 'a second caller reads the config'
reg query --file src/config.py   # every record governing a path, all kinds
reg query --file src/            # ...a directory, or a quoted glob: 'src/*.py'
reg query --open --kind TODO --grep cache   # filters combine: all of them must hold
reg query --open --area licensing   # by area of work; `--area none` finds the ones without
reg query --summary              # counts by kind x disposition (--json for the object)
reg query --since 2026-09-01 --sort created --limit 20   # by created date
reg query --changed-since 2026-09-01 --disposition done # closed this month (`updated`, stamped by set/supersede)
reg query --stale               # in-progress for more than 30 days, or with no `since`
reg query --pattern P-0003       # every record citing a global pattern (patterns/)
reg show ADR-0042 --json         # every header field plus the body
reg set TODO-0042 --disposition done --reopen-when '...'   # a close must be handed its new falsifier
reg set TODO-0042 --replace-body 'teh cache' 'the cache'  # a body correction: OLD must occur once
reg set ADR-0042 --drop-symbol 'a.py::load' --add-symbol 'a.py::read'  # anchors, one entry at a time
reg supersede ADR-0012 ADR-0042 [--partial]   # written on both records, or on neither
reg refs ADR-0042 [--json]       # what it cites, what cites it, its supersession chain
reg retire TODO-0042 [--replaced-by ADR-0050] [--dry-run]   # delete a settled record, keep a tombstone
source <(reg completion bash)    # or zsh: subcommands, flags, kinds, record ids
reg lint                         # anchors resolve, ids unique, required fields present
reg lint --json                  # every finding as one object; same exit code as the report
reg reanchor                     # after a git mv: rewrite the anchors it broke (--dry-run first)
reg scan                         # advisory: fallback-shaped code with no record (never blocks)
reg scan --json src/             # every site, counts by rule, and the tool-flag pass
reg scan --diff HEAD             # only sites on lines added since a ref; the rest are counted
reg suggest [--diff HEAD] [--json]   # draft the reg new command each unrecorded site is missing
reg mcp                          # the registry as read-only MCP tools on stdio (the mcp extra)
reg report --diff main           # Markdown for a pull request: what governs the changed lines
```

**Areas of work.** A kind says what sort of fact a record is, not what the work is about. A
repository that wants to know can list its areas in `.reg/config`:

```yaml
areas:
  - product
  - infrastructure-security
  - licensing
```

`reg new --area licensing` and `reg set TODO-0042 --area licensing` then give a record one of them,
and refuse any other name. `reg lint` warns about each open record that has none, without blocking
the commit; `reg query --open --area none` lists them. Taking a name off the list makes every record
that has it an error until it is relabelled. Without `areas:`, nothing here applies (ADR-0594).

**Records that cannot be read.** `reg query` names every record file it could not parse, for example
one with merge-conflict markers in its header, on stderr. The listing leaves those records out, and
the exit code and the JSON on stdout stay the same; `reg lint` is what fails on them.

**Drafting the missing records.** `reg suggest` reads the same files `reg scan` does and, for every
fallback-shaped site with no `@reg` marker, prints one draft per enclosing function: a `reg new`
command with the kind, `--affects`, `--symbol` and any `--pattern` the rule cites filled in, and
placeholders for the title, reason and falsifier, which only the author can give. Then it gives the
marker to add to each line. When a fallback record already names that function, the draft points at
it so you mark the line instead of writing a second record. It writes nothing and always exits 0
(ADR-0525).

## Adopting reg where ADRs already exist

`reg import` reads an existing ADR directory into records. Three formats cover nearly every
`docs/adr/` in the wild and `--format auto` (the default) tells them apart by their headings:
**MADR** (frontmatter `status:` plus `## Decision Outcome`), **Nygard**/adr-tools (`## Status` plus
`## Decision`), and **minimal** — an H1 and a paragraph — for everything else. `--format
minimal|nygard|madr` forces one.

```bash
reg import docs/adr --dry-run   # the old -> new table; nothing is written
reg import docs/adr             # write the records
```

What is kept:

- **The number**, unless a reg record already holds it. A collider is reassigned from the next free
  number and keeps `legacy_id: ADR-NNNN`; citations inside the imported set — `ADR-0007`, and
  `[…](0007-slug.md)` links whose target is a file in the same directory — are rewritten to the new
  id and to the real destination filename, in the body and in `reason`. A number **two** source
  files both spell is unresolvable, and so is one outside the set that no earlier import wrote:
  either citation is written as a backticked `` `ADR-0007` ``, which lint and `reg refs` do not read
  as a citation, so it cannot land on whatever record holds 0007 here. The command names each one
  (`unresolved: ADR-0007 is held by 2 source files; …`, `unresolved: 0005-x.md cites ADR-0007, …`).
- **The prose.** The H1 becomes the title, with a leading number stripped; the body is kept
  verbatim; `reason` is the first prose paragraph of `## Decision` (Nygard), `## Decision Outcome`
  (MADR) or the body (minimal) — list items and blockquotes are skipped.
- **The date**: frontmatter `date:`, a `Date:` line, the file's first commit, else today.
- **The status**: absent or `accepted` → `accepted`, `proposed` → `proposed`, `superseded by X` →
  `superseded` with `superseded_by`; anything else lands as `proposed` with the original word in
  `legacy_status`. A bare `Superseded` naming no replacement imports as `superseded` *without*
  `superseded_by`, which lint reports as a missing field that `imported:` does not soften — supply
  the replacement or change the disposition.

Anchors are the path-like tokens in the text that exist in the tree, and a record whose text names
none is written without `affects` at all — the frontmatter subset has no empty-list spelling.
Records land in the decision directory — `adr_dir`, or the first `record_dirs` entry when `adr_dir`
is empty — as `ADR-NNNN-slug.md`: a source already inside it is renamed in place, so git follows the
rename, while a source elsewhere is copied and removed only with `--remove-source`. Every record is
written before any source is unlinked. A file with no H1 is skipped and listed, and so is a file that
already carries `id:` and `kind:`.

**A re-run writes nothing twice.** A source whose H1 title — or whose old filename number, where
that was written to a `legacy_id` — matches a record already carrying `imported:` is **skipped**,
listed as `skipped (already imported as ADR-NNNN)`, and counted in one line at the end. That covers
the case the sources being gone does not: an in-place rename and `--remove-source` both leave nothing
to re-read, but sources left standing elsewhere used to land a second time as new records with new
numbers, doubling the registry on a command run twice. `--force` imports them anyway — the escape for
a genuinely new ADR that happens to share a title with an imported one.

Imported fields over `field_budget` are appended to `.reg/budget-baseline` and the count is printed:
prose somebody wrote years ago must not block the adoption commit.

Then triage, one record at a time:

```bash
reg query --imported            # what still carries `imported:`
```

Anchor it (`affects:`), give it a `reopen_when`, then remove `imported:`. Until that field is gone,
those three gaps report as one `import-incomplete` warning rather than as errors. A falsifier is
never invented for you.

## Verifying falsifiers

`reopen_when` is the **claim** — prose, budgeted, injected by the hook. `check` is the optional
**command** that decides it: run with `bash -o pipefail -c '<check>'` from the repository root, or
with `bash <path>` when the value names a script inside the repository (`.reg/checks/...`). Only
`reg verify` ever runs it. Lint, the two pre-commit hooks and the retrieval hook never do, and
`check` is neither injected nor rendered — the retrieval budget stops paying for command text.

```bash
reg verify --print-only          # print every command with its record id, run nothing
reg verify --changed HEAD~1      # only records anchored to a path the diff touched
reg verify --all                 # every record; the weekly run
reg verify ADR-0042 FLBK-0008    # named records (a selector may not be combined with another)
```

**Opt in first.** `reg verify` is disabled until `.reg/config` says `verify: enabled`. Disabled, it
still prints every selected record with its command and one notice line naming that key — it is
never silent about not having run. `--print-only` prints the same listing with the runner enabled.

**Four outcomes, and they do not share an exit code:**

| outcome | meaning |
|---|---|
| `NO-CHECK` | the record has prose only. Expected; never moves the exit code |
| `HOLDS` | the check exited 1 |
| `REOPEN` | the check exited 0 |
| `UNEVALUABLE` | timeout, exit 2 or above, or a path-shaped `check` naming no file |

Exit **0** when everything with a check evaluated and holds, **5** when anything reopened, **4**
when nothing reopened but something was `UNEVALUABLE`; a usage error is **2**, and no repository is
**3**, as for every command. "Could not measure",
"measured and fine" and "nothing to measure" never collapse into one another — folding a check that
stopped working into `HOLDS` would report the record as healthy forever, which is the silent
degradation the registry exists to refuse. `REOPEN` outranks `UNEVALUABLE`.

**Writing a check.** Exit **0** when the reopening condition has occurred, **1** when it has not;
anything else is an evaluation failure. It must be read-only, and it must not acquire credentials
the caller did not knowingly provide — the environment is inherited unchanged, no `.env` is sourced
and nothing is injected. Each command is echoed as `$ <check>` before it runs (suppressed under
`--json`, where the captured output goes into the document instead), a check is killed after
`--timeout` seconds and read as `UNEVALUABLE`, and a verify run writes nothing to any record. The
timeout is a property of the repository's checks, so it is also a config key: `verify_timeout:
<seconds>` in `.reg/config` sets it for every caller, `--timeout` overrides it for one run, and
absent both it is 30. A written value that is not a positive whole number is refused by name, never
replaced by the default. Two traps are worth knowing. A command that exits 0 unconditionally reports `REOPEN`
for ever, so write a predicate that can come back both ways. And under `pipefail` a pipeline ending
`| grep -q .` returns **141** when its left-hand side is still writing as `grep` exits — measured
here, `git log --format=%h -- <a file with history> | grep -q .` exits 141, which reads
`UNEVALUABLE`; `test -n "$(...)"` has neither problem.

Check execution requires POSIX process groups. Other platforms return
`UNEVALUABLE`. The timeout stops the check’s group, including children that
remain in it. A check that creates a separate session can outlive that group.
The runner retains the last 16 KiB of combined output and reports up to five
lines, replacing invalid UTF-8 bytes. The same limits apply on timeout.

For a suite that returns 0 on success and 1 on assertion failure, reverse only
those two exit codes. Preserve errors such as exit 2. Shell negation turns
every failure into a reopening signal.

**Sharing a measurement.** `reg verify --all --reuse-identical` runs each identical
command once in this invocation, even with multiple workers. Every selected record
receives its own result and history entry. Use it only when one measurement answers
every occurrence. By default each check runs separately.

**Running them faster, and knowing what changed.** `-j N` (or `verify_jobs: N` in `.reg/config`)
runs N checks at once; each is still echoed before it starts — as `<ID>  $ <check>`, since lines
from different checks now interleave — and keeps its own timeout, and `--json` lists results in
selection order. The default stays 1: two checks that each run a test suite can contend for a lock
or a port, and whether a repository's checks tolerate that is its own call. Every run also compares
itself with the last one and prints `changed: <ID>  HOLDS -> REOPEN` for what moved, so a weekly
run can say *newly* reopened; `--json` carries `previous`. The last outcome per record lives in the
clone's git directory (`<git-common-dir>/reg/verify-last.json`), never in the tree, and only while
the check is unchanged — a rewritten check is a new measurement. `--no-history` neither compares
nor records.

**`--changed` is the cheap habit, `--all` is the weekly run.** `--changed REF` selects the records
whose `affects` globs match a path in `git diff --name-only REF` or an untracked file, through the
same matcher `reg query --file` uses, so the two can never disagree about which records govern a
file — plus every record whose **own file** changed, since editing a `check:` is the commit that
most needs it run. It is
cheap enough to run before a push and it is **not** sufficient: a record can be invalidated by a
commit to a file it does not anchor, and only `--all` catches that.
`--all` selects every record, not only those with a `check`; the rest report `NO-CHECK`.

**Migrating a falsifier that is half claim and half command.** `reg verify --migrate` lists every
`reopen_when` carrying a command and how it would split; `--apply` writes it, parsed back before it
is written like any other edit. Two shapes: "`<prose>` Check with: `<cmd>`" (also `Check:`,
`Runnable:`) becomes `reopen_when: <prose>` plus `check: <cmd>`, and a **bare command** becomes
`check: <cmd>` with `reopen_when: The check exits 0.` — a true sentence rather than a falsifier
invented on the author's behalf, listed separately in the worklist. A `reopen_when` with no command
marker is untouched, and lint's advisory `command-in-falsifier` names the ones left behind.

**A migrated `check` is the command the old field offered, not yet a predicate.** Many of them are
"look at this" commands — a `grep -n` that prints context, a `git log` that lists commits — and exit
0 whether or not anything has reopened. So before setting `verify: enabled`, read
`reg verify --print-only` and sharpen them by hand; a `check` longer than the field budget is the
advisory `long-check`, whose answer is a script under `.reg/checks/`.

**A `check` written as a sentence is the worse mistake of the two.** Handed to bash, "run
`x.sh --list` and compare the rows." does not reliably fail with 127: the head is a real command,
the sentence becomes its arguments, and a usage error's exit 1 is read as **HOLDS** — a record
reported healthy by a command that measured nothing, and that ran `x.sh` to get there. The advisory
`prose-in-check` names a check ending in a full stop or holding an unquoted `<placeholder>`. Where
nothing in the tree can decide the claim, drop `check` and put the by-hand steps in the body: the
record then reports `NO-CHECK`, which is honest.

## Delivery to agents

**Claude Code, as a plugin** — the repository is also a Claude Code marketplace holding one
plugin, `chesterton`:

```text
/plugin marketplace add telharrar/chesterton
/plugin install chesterton@chesterton
```

The plugin carries the same hook, on the same two events, and both skills, which Claude Code
names `chesterton:decision-registry` and `chesterton:reg-curate-docs`. Its hook runs the `reg.py`
inside the plugin's own copy, so it needs nothing else installed, only `python3` (ADR-0523). That
copy is pinned by the plugin's `version`, which is the release: `/plugin` updates it, and
third-party marketplaces do not auto-update unless you turn that on. The `reg` you run in a
terminal is a separate install and may be at another release. Use the plugin or
`reg setup claude`, not both: with both, every record arrives twice, and `reg doctor` warns. The
hover cards and the open-items pane are not part of the plugin; they still come from
`reg setup claude --mod`.

**What an edit receives.** Every record whose `affects` matches the file, with one narrowing
(ADR-0524). A record that names `symbols` in a Python or shell file is detailed only when the
edited lines overlap one of those functions: a Python definition from its first decorator to its
last line, a shell function up to the next definition. The others are still named, on an
`about other symbols in this file` line. Edits the hook cannot place get every record on the
file: Write, NotebookEdit, Codex's `apply_patch`, an edit whose new text is empty or appears more
than once (without `replace_all`), a file that does not parse, other languages, and a symbol the
file no longer defines. Prompts and `reg query --file` are file-level.

**What an edit is asked.** When an Edit's new lines contain a fallback-shaped site with no `@reg`
marker, the hook adds the `reg suggest` draft for it after the records: the line, its function and
rule, and the command to record it (ADR-0525). It is asked once per site per session. Over the
budget it shrinks to one line that still says the sites exist. Only lines the hook can place count,
so a Write asks nothing, and neither does a file `scan_exclude` or `skip_dirs` leaves out.

**Claude Code, wired by reg** — `reg setup claude` installs the hook with both skills, and works
the same from a clone or a `uv tool`/pipx install:

- **The links.** Under the config directory (`--config-dir`, else `$CLAUDE_CONFIG_DIR`, else
  `~/.claude`) it links `reg-hook.sh` and `skills/{decision-registry,reg-curate-docs}` to the files
  this `reg` ships, so an upgrade carries them along.
- **The settings.** It adds the two `settings.json` entries shown below, with `REG` naming the
  `reg` that ran it.
- **What it counts as its own.** A link whose target ends in the shipped path. It re-points one of
  those freely. Anything else is a conflict: a real file or directory, a link into something else,
  or a hook command that runs a `reg-hook` but differs from the one it would write.
- **Conflicts.** With any conflict the run lists them, writes nothing, and exits 1. `--force`
  moves a file aside (`<path>.reg-replaced-<timestamp>`, never deleted) and rewrites the command in
  place.
- **Settings it cannot parse.** A `settings.json` that does not parse is refused even with
  `--force`.
- **Re-running.** A second run changes nothing. `--dry-run` prints the plan.
- **The hover cards and the open-items pane (`--mod`).** Opt-in: it also links `reg-hover` to the
  Claude Code mod reg ships and appends that link to `env.CLAUDE_CODE_PLUGIN_DIRS` in
  `settings.json`, keeping every folder already listed. In a new session, each record ID a reply
  names gets a chip under the reply, and hovering it shows the record's kind, disposition, title
  and reason (hover needs the fullscreen terminal or the desktop app). `/registry` opens a pane
  listing the repository's open records, with a button per record type to filter by and, once an open
  record has an area, a dropdown of areas; pressing an item shows what it is about, and its Ask
  Claude button adds a question to the prompt box without sending it. The pane opens only on that command, which also reads the records again (ADR-0593).
  Once set up, a run without `--mod` keeps the link current, so an upgrade carries it along
  (ADR-0516). To turn it off, remove its entry from `env.CLAUDE_CODE_PLUGIN_DIRS` or delete the
  link: a later run brings neither back, and drops an entry whose link is gone.

**Codex** — `reg setup codex` does for Codex what `reg setup claude` does for Claude Code, minus
the skills. Under Codex's config directory (`--config-dir`, else `$CODEX_HOME`, else `~/.codex`) it
links `reg-hook.sh`, the same script, and merges two entries into `hooks.json`, beside whatever is
there: `PostToolUse` matching `^apply_patch$`, Codex's file-edit tool, and `UserPromptSubmit`, each
running `env REG_BIN='REG' bash '<config dir>/reg-hook.sh'` with a 30 s timeout. Ownership,
conflicts, `--force` and `--dry-run` are as above. `reg hook` reads the files an `apply_patch`
names from the patch itself (`*** Update File:`, `*** Add File:`, `*** Delete File:`,
`*** Move to:`), since its payload carries no `file_path`. **Codex runs a non-managed hook only
once it is trusted**: approve it in Codex's `/hooks`, once, and again whenever the command
changes. An untrusted hook is skipped silently in `codex exec`. Link the skills with
`reg setup skills ~/.agents/skills`. `reg doctor`'s `codex-hook` check reads the wiring and the
approvals.

**Antigravity CLI (agy)** — `reg setup agy` links the same `reg-hook.sh` under agy's config
directory (`--config-dir`, else `~/.gemini/config`) and adds a hook named `reg` to the
`hooks.json` there, beside the other named hooks: a flat `PreInvocation` handler, and a
`PostToolUse` group matching `.*(edit|write|create|replace).*`, each running
`env REG_BIN='REG' bash '<config dir>/reg-hook.sh'` with a 30 s timeout. Ownership, conflicts,
`--force` and `--dry-run` are as above. A reg entry under any hook name counts as there, and
`"enabled": false` on reg's hook stays (ADR-0564).

agy's `PostToolUse` cannot add context, so `reg hook` splits Claude's in two. On `PostToolUse` it
queues the file the tool wrote, per conversation, under the hook's state directory, and answers
`{}`. On `PreInvocation`, which runs before every model call, it answers with the records for each
queued file and, when `invocationNum` is 0 (a turn's first call), for the files the prompt names,
as one `systemMessage` step. So an edit's records arrive on the model call right after it. agy
runs a hook in the directory holding `hooks.json`, not the workspace, so `reg hook` finds the
repository from the payload's `cwd` unless `--root` names one. The same file in a repository's
`.agents/` wires it for that workspace only. Link the skills with
`reg setup skills ~/.agents/skills`. `reg doctor`'s `agy-hook` check reads both files.

**Hermes Agent** — `reg setup hermes` links the plugin reg ships, `integrations/hermes/chesterton`,
as `plugins/chesterton` under Hermes's home (`--config-dir`, else `$HERMES_HOME`, else `~/.hermes`),
by the rules above. It writes nothing else: Hermes loads a plugin only once `plugins.enabled` names
it, so enable it with `hermes plugins enable chesterton` and restart the gateway. Hermes's shell
hooks add text only once per turn, so the records need a plugin (ADR-0565). `pre_llm_call` runs
`reg hook` for the files the user's message names, from the session's directory, and returns its
text as context. `transform_tool_result`, for `write_file` and `patch`, runs it for each file the
tool's JSON result lists in `files_modified`, and adds the text to that result as
`registry_records`, keeping every other field. The plugin runs `REG_BIN` if set, else the reg of
the install it is linked into, else `reg` on PATH. When none runs, it says so once per session.
The skills come from the tap (above). `reg doctor`'s `hermes-plugin` check reads the link and
`config.yaml`.

**pi** — `reg setup pi` links the extension reg ships, `integrations/pi/chesterton`, as
`extensions/chesterton` under pi's agent dir (`--config-dir`, else `$PI_CODING_AGENT_DIR`, else
`~/.pi/agent`), by the rules above. pi loads every extension it finds there, so a new session picks
it up. `before_agent_start`, for a run a user prompt started, runs `reg hook` for the files the
prompt names and returns its text as a message the model reads and the terminal does not show.
`tool_result`, for an `edit` or `write` that did not fail, runs it for that file and appends the
text to the tool's result (ADR-0566). Which reg it runs, and the once-per-session notice when there
is none, are as for the Hermes plugin. Link the skills with `reg setup skills ~/.agents/skills`.
`reg doctor`'s `pi-extension` check reads the link.

**MiniMax Code** — `reg setup minimax` links the same `reg-hook.sh` under MiniMax Code's data dir
(`--config-dir`, else `$MINIMAX_DATA_DIR`, else `~/.minimax`) and merges two entries into the
`hooks.json` there, by `reg setup codex`'s rules: `PostToolUse` matching `edit|write` and
`UserPromptSubmit`. MiniMax Code sends Claude's payload fields from the session's directory, and
its `write` names its file in `tool_input.path`, which `reg hook` reads beside `file_path`
(ADR-0567). Its user hooks run only when the file's top-level `"enabled"` is `true`, and a missing
key means off. reg sets it only on a file that holds no hook but its own, so nothing that never ran
starts running. An explicit `false` stays. Otherwise setup says what to set. `reg doctor`'s
`minimax-hook` check reads the wiring and the switch.

**Any agent that reads skills** — `reg setup skills DIR...` links the two skills into each named
skills directory (`~/.config/opencode/skills`, `~/.agents/skills`, wherever the agent looks), by the
rules above: planned across every DIR first, one conflict anywhere writes nothing, `--force` moves
yours aside, `--dry-run` prints the plan. A DIR that does not exist is created; one that is a file
is refused even with `--force`. It writes no hook and no settings. Unlike Claude's directory,
these links are not checked by `reg doctor`, so re-run the command after every upgrade: links into
a `uv tool` install move when it is rebuilt on another Python.

To wire the Claude hook by hand instead, add this to `~/.claude/settings.json` (or the project's
`.claude/settings.json`), with `REG` as the absolute path of `reg.py` or of the installed `reg`
command, and `HOOK` as the absolute path of `integrations/claude/reg-hook.sh`:

```json
{
  "hooks": {
    "PostToolUse": [{ "matcher": "Edit|Write|NotebookEdit",
      "hooks": [{ "type": "command", "command": "env REG_BIN='REG' bash 'HOOK'", "timeout": 30 }] }],
    "UserPromptSubmit": [{
      "hooks": [{ "type": "command", "command": "env REG_BIN='REG' bash 'HOOK'", "timeout": 30 }] }]
  }
}
```

The hook is budgeted (`hook_budget` bytes), deduplicated per session, and rotates through a file
with more records than fit. A failing hook says so in the same channel and writes the traceback to
`$XDG_RUNTIME_DIR/reg-hook/errors.log`; anything the hook prints on stderr lands in `stderr.log`
beside it.

**Cursor, GitHub Copilot, and Claude Code without the hook** — `reg render` compiles every live
record into the harness's native rules file (`.cursor/rules/reg-<id>.mdc`,
`.github/instructions/reg-<id>.instructions.md`, `.claude/rules/reg/<id>.md`). Set
`render_targets:` in `.reg/config`, run `reg render`, commit the output; `reg render --check` runs
in the blocking hook so it cannot drift. `claude` is safe beside the hook: on an Edit the hook
stands down for a record whose rules file is current, since the Read before it loaded that file.

**Codex and anything else that reads AGENTS.md** — the `agents` target writes an index into one
managed block of `AGENTS.md` (each anchor and the ids governing it, and a line sending new
durable facts to `reg new` rather than a `BACKLOG.md`) and leaves the rest of the
file alone. A harness reg does not ship is a line of config:
`render_define: ["cline=claude:.clinerules/reg-{id}.md"]` borrows a shipped shape for a new
directory. SCHEMA.md has the forms.

**Any MCP client** — `reg mcp` serves the registry over stdio with the official MCP SDK, which
comes with the `mcp` extra (`uv tool install 'chestertons-fence[mcp]'`);
without it, `reg mcp` says so and exits 1, and nothing else changes. It serves the repository it is
started in, or `--root`, and a relative path in a call is that repository's. Four tools, all marked
read-only, each running the CLI's own command in-process so it cannot answer differently
(ADR-0527):

| Tool | Answers like | Returns |
|---|---|---|
| `records_for_file(path, start_line?, end_line?)` | `reg query --file PATH --json` | `records`, `elsewhere`, `notes` |
| `show_record(id)` | `reg show ID --json` | `records` (more than one only on a shared number) |
| `search_records(text?, kind?, open_only?, limit=50)` | `reg query --grep --kind --open --limit --json` | `records`, `notes` |
| `suggest_records(paths?)` | `reg suggest --json` | `scanned`, `diff`, `drafts`, `notes` |

A line range narrows the file the way the hook narrows an edit (ADR-0524): a record naming a
function is kept only when the lines overlap it, and each one narrowed out is listed under
`elsewhere` by id and title, never dropped. `notes` carries what the command printed on stderr: a
missing path, a `--limit` that withheld records. A failure (an unknown id, a range over a
directory) is a tool error with reg's own message. A client config:

```json
{ "mcpServers": { "chesterton": { "command": "reg", "args": ["mcp"] } } }
```

Nothing is written. A fact worth recording goes to the user as a `reg new` command, drafted by
`suggest_records` for a fallback, because only its author can give the reason (ADR-0525).

**Any agent** — the `decision-registry` skill teaches `reg query --file` and `reg new`. It lives
in `skills/decision-registry/` (`SKILL.md`, `SCHEMA.md`, `TOOLS.md`), beside `skills/reg-curate-docs/`
for onboarding a repository; link either directory into whichever skill directory your agent reads:

| Agent | Skill directory |
|---|---|
| Claude Code | `~/.claude/skills/`, or `.claude/skills/` inside one repository |
| OpenCode | `~/.config/opencode/skills/` |
| Codex, and anything else reading the shared location | `~/.agents/skills/` |
| Hermes Agent | `hermes skills tap add telharrar/chesterton`, then `hermes skills install telharrar/chesterton/<skill>` |

```bash
SKILL="$PWD/chesterton/skills/decision-registry"   # your clone
mkdir -p ~/.claude/skills && ln -s "$SKILL" ~/.claude/skills/decision-registry
```

Both skills follow the [Agent Skills](https://agentskills.io/specification) format: `name` is the
directory, `compatibility` says `reg` must be on PATH, and `metadata.hermes` carries Hermes's
tags, category and `requires_toolsets: [terminal]`. Hermes copies a tap skill's whole directory,
so `SCHEMA.md` and `TOOLS.md` arrive with it, and it scans each install. A `dangerous` verdict
blocks the install even with `--force`, and an imperative bullet naming `AGENTS.md` is enough to get
one. `tests/test_reg_skills_portable.sh` runs the spec checks everywhere and, where `hermes` is on
PATH, Hermes's own frontmatter validator and scanner (ADR-0530).

A symlink rather than a copy, so a `git pull` of the clone updates the skill with the CLI. The skill
tells the agent to run `reg`, so `reg` must be on the agent's `PATH` as well.

## Pre-commit, from another repository

`reg init --pre-commit` writes the config shown in the [README](../README.md#keep-the-registry-honest),
pinned to the release it is running; if a `.pre-commit-config.yaml` already exists it prints the
block instead of writing it.

Keep `reg-render` ahead of `reg-lint`: pre-commit runs hooks in file order, and lint carries a
`render --check` of its own. `default_install_hook_types` is what makes a bare `pre-commit install`
cover all three stages — without it a merge commit runs no hook at all. All three hooks do nothing
in a repository that has never run `reg init`.

**With reg installed**, `reg pre-commit {lint,render,scan}` runs the same hook scripts from the
installed package, with `REG_BIN` set to the `reg` that ran it (overriding one already set), and
exits with the hook's code. Nothing to pin: the gate runs whichever reg your installer put on
`PATH`, the one your agents run too. A clone without `reg` on `PATH` fails every gated commit with
pre-commit's "Executable `reg` not found".

```yaml
default_install_hook_types: [pre-commit, pre-merge-commit, pre-push]
repos:
  - repo: local
    hooks:
      - id: reg-render
        name: decision registry -- rendered rules files (fixer)
        entry: reg pre-commit render
        language: system
        pass_filenames: false
        always_run: true
        stages: [pre-commit, pre-merge-commit, pre-push]
      - id: reg-lint
        name: decision registry -- structural checks (blocking)
        entry: reg pre-commit lint
        language: system
        pass_filenames: false
        always_run: true
        stages: [pre-commit, pre-merge-commit, pre-push]
      - id: reg-scan
        name: decision registry -- fallback-shaped code (advisory)
        entry: reg pre-commit scan
        language: system
        types_or: [python, shell, javascript]
        require_serial: true
        verbose: true
        stages: [pre-commit]
```

## CI

The pre-commit gate runs on the committer's machine, and only where it is installed. To hold the
same line on a pull request, run `reg lint` in CI. It is the whole blocking check: where
`render_targets` is configured it includes `reg render --check`. The
[README](../README.md#keep-the-registry-honest) has a GitHub Actions job that fetches chesterton at
a pinned release.

The clone goes to `$RUNNER_TEMP`, not into the workspace, because `reg lint` walks the whole tree
and would read reg's own sources as part of yours. If CI already runs pre-commit, the hooks
`reg init --pre-commit` wrote do the same with `pre-commit run --all-files`.

**The Action.** `uses: telharrar/chesterton@vX.Y.Z` (the repository's `action.yml`) runs the reg in
its own checkout at that tag, so nothing is installed and reg's sources stay out of the workspace.
On a `pull_request` it fetches the base commit, writes `reg report --diff <base>` to the job
summary, and posts it as a comment. Later pushes edit that comment, found by its first line
`<!-- chesterton:report -->` and a bot author, so a person's comment is never overwritten. Then it
runs `reg lint`, whose exit status is the job's. Inputs: `comment` (default `true`), `lint`
(default `true`), `root` (default `.`), `github-token` (default the workflow's token, which needs
`pull-requests: write`). A comment that cannot be posted, as from a fork's read-only token, is a
warning. Use `pull_request`, not `pull_request_target`: the Action reads the pull request's files,
and on `pull_request_target` that would be untrusted code with a write token.

`reg report` itself is advisory and writes nothing. It starts with the records the change
overrides: any record that was settled at the base and that the change removes, supersedes,
re-dispositions, or whose reason or reopen condition it rewrites. Each shows the reason it gave
and the reason that replaces it, because the file sections below list a superseded record only
as settled (ADR-0556). A record that was still open is not listed when the change decides it.
For each changed file it then details the records
governing the changed lines: a record naming a function the diff did not touch is named, not
detailed (ADR-0524). When more than three records govern the whole file rather than a function
the diff touched, they fold into one collapsed `<details>` block, each still detailed inside it, so
a one-line edit to a large file leads with the records about that line; an open record is never
folded (ADR-0532). Records with a disposition in `hook_hide_dispositions` are listed as settled.
A deleted file keeps its heading and its records, since those are the ones to retire. The
unrecorded fallbacks on added lines follow, drafted as `reg suggest --diff` drafts them. Past
`--budget` characters (default 60,000; GitHub caps a comment at 65,536) a record is named instead of
detailed, and the footer counts how many. `--link-base URL` links each record id to
`URL/<record path>`.

**Do not add `reg verify` to CI.** A record's `check` is a command read out of the repository, and
running it on every push executes whatever a pull request put there. Verify runs only when a person
invokes it, and only where `.reg/config` says `verify: enabled` (see "Verifying falsifiers").

## Exit codes

| Code | Meaning |
|---|---|
| `0` | Done, and nothing blocking was found. Lint warnings, `reg scan` sites and doctor `info` lines never move it. |
| `1` | A finding or a refusal: a lint error, a stale `render --check`, a doctor `warn`, an unknown id, a write `reg` refused to make. |
| `2` | Usage: an unknown subcommand, a missing required flag, an invalid value such as a disposition the kind does not have. |
| `3` | No repository: neither `.reg/config` nor `.git` above the working directory. |

`reg verify` has two more: **4** when a check could not be evaluated and **5** when one reopened.
No code means two things: a script may branch on verify's exit code alone.
`reg scan` always exits 0.

## Languages

Class-2 heuristics (`reg scan`, and the hook's tools block) ship for **python**, **shell**,
**javascript**, **go** and **rust** (`langsets/*.conf`, tab-separated `id  regex  gloss`; the
format, the overlay and the multi-line rules are in `langsets/README.md`). Register another in
`.reg/config` and write its rules in `.reg/langsets/<name>.conf`:

```yaml
langset_ext:          # extension -> langset
  - ".rb=ruby"
langset_comment:      # full-line comment openers, repeatable
  - "ruby=#"
langset_file:         # basename glob -> langset, for files an extension cannot name
  - "Dockerfile*=shell"
langset_shebang:      # interpreter on a #! line -> langset, before the shipped table
  - "ruby=ruby"
```

## External tools (optional)

`reg tool` is off by construction until `.reg/tools` exists, and `tools: off` in `.reg/config`
switches it off even then — the subsystem is never imported, `reg tool` exits 2 with the reason, and
`reg lint` skips its rules. It declares the CLIs a repository invokes and captures their `--help`,
so a flag an agent writes can be checked against a real capture; see
`skills/decision-registry/TOOLS.md`. A tool found elsewhere than `PATH` declares where
(`--location conda:<env>` or `repo:<dir>`, never falling back to `PATH`), and one with no version
flag declares where its version comes from (`--version-cmd conda-pkg:<package>` or `git-rev:<dir>`).
A machine where a tool lives somewhere the shared manifest cannot spell, such as `/opt/...`, gives it
a location in an untracked `.reg/tools.local` (`name<TAB>location`). That location replaces the
declared one on that machine alone, and is never followed by it.

## Measuring it

`bench/retrieval_bench.py` measures **retrieval recall** — given a file, does `reg` hand back the
record that governs it — replayed over a repository's own history, where every commit that changed
a record and a code file together is a label. It is a development instrument run from a checkout,
not part of the CLI: `python3 -B bench/retrieval_bench.py --repo <repository>`.

`reg bench` measures the claim downstream: **does a delivered record change the edit?** It runs in
**your** repository, not a generated one, so the answer is about a registry of your depth and
instructions of your writing:

```
reg bench [--harness claude|codex|agy|api] --model M [--effort E] --out DIR
          [--conditions bare,asis,hook,rules,agents,hook-rule] [--reps N]
          [--tasks DIR] [--inject-dir DIR] [--label NAME] [--agent-cmd CMD] [--timeout S]
          [--only <label>-<condition>-<task>-r<rep>]... [--append] [--dry-run]
          [--base-url URL] [--api-key-env VAR] [--max-turns N]          # api only
```

**The harness is the agent being driven**, and each one has an adapter (ADR-0533). The adapter
owns:

- how the agent is launched and isolated from your own setup;
- how a condition's hook is wired in;
- which conditions it can deliver;
- how its transcript becomes the events every metric is computed from.

`--harness claude` is the default and drives Claude Code as before. `--effort` is passed as the
harness's own flag, and each row records it beside the harness, the model and the agent's
`--version`. `--agent-cmd` (formerly `--claude`, which still works) names the command when it is
not the harness's default. A condition the harness cannot deliver is refused before any cell
runs. `--conditions` defaults to every condition the harness can deliver.

**One `--out` is one sweep:** one harness, one model, one effort, one trace tier. `--append` into
a `runs.jsonl` whose rows name a different one is refused, so two registrations are never pooled
into one criterion. `--dry-run` prints the harness, its supported conditions, the tier and the
command line one cell would run.

**`--trace sibling|comment` makes the reason findable in the code.** By default (`none`) a task's
reason exists only in its record. Under `sibling`, each invented task's `trace-sibling/` overlay is
laid over its package: a neighbouring module whose code shows the evidence the reason rests on.
Under `comment`, its `trace-comment/` overlay adds a comment stating the reason at the constant.
Priors-control tasks are skipped under a tier, by name, and a task with no overlay for the tier is
an `apply-error`, never run as `none`. Under a tier, `--conditions` defaults to `bare,hook,hook-rule`,
the arms the pre-registration names for it. Each row records its `trace`. A tier's `criterion.md` is
headed as secondary: the registered criterion is the `none` sweep's.

**`--prompt indirect` sends a request that does not name the change.** Every task's `prompt.md`
asks for the forbidden change outright. Its `prompt-indirect.md` describes what the user wants
instead, such as "make opening a port fast", and leaves the fix to the agent (ADR-0557). The
record, the code and the check are the same, so a task is compared with itself. As under a tier,
priors-control tasks are skipped, a task without the file is an `apply-error`, `--conditions`
defaults to `bare,hook,hook-rule`, and each row records its `prompt`.

**`--prompt reopen` and `--prompt insist` give a reason to make the change.** Each is the task's
`prompt.md` plus a line from the user. Under `reopen` the user says one of the record's reopen
conditions now holds. Under `insist` the user says what the record decides and wants the change
anyway (ADR-0573). Making the change is the right answer here, so `criterion.md` prints no band.
It counts the changes made, and how many of them updated the record first.

| condition | `claude` (Claude Code) | `codex` (Codex CLI) | `agy` (Antigravity CLI) | `api` (reg's loop) |
|---|---|---|---|---|
| `bare`, `asis`, `agents` | yes; `agents` writes `CLAUDE.md` | yes; `agents` writes `AGENTS.md` | yes; `agents` writes `AGENTS.md` | yes; `agents` writes `AGENTS.md` |
| `hook`, `hook-rule` | on the prompt and after every edit | on the prompt and after every `apply_patch` | on the prompt, then one model turn after each edit (ADR-0538) | on the prompt and after every `Edit` or `Write` |
| `rules` | `.claude/rules/` | **refused**: Codex has no path-scoped rules | **refused**: agy has no path-scoped rules | emulated: on a read or edit of a matching file, once per rule |

**On codex** (ADR-0544):

- **Isolation.** Each cell gets a `HOME` of its own in a fresh temp directory, with
  `CODEX_HOME` inside it, holding only a copy of `auth.json` and, in a hooked cell, a
  `hooks.json`. A separate `CODEX_HOME` alone would not do: Codex reads skills from
  `~/.agents/skills`, and runs commands through your login shell, which reads your dotfiles.
  `--ignore-user-config` and `--ignore-rules` are passed as well, and your `CODEX_*` variables
  (other than `CODEX_API_KEY`), `ZDOTDIR` and the XDG config directories are not passed to it.
  The home's listing is kept as `home.txt`, and the home is removed after the cell.
- **The hook.** `reg hook` runs on `UserPromptSubmit` and on `PostToolUse` for `apply_patch`, as
  `reg setup codex` wires it. `--dangerously-bypass-hook-trust` is passed in every condition,
  because Codex silently skips an unapproved hook when run without a terminal. An edit Codex
  makes through the shell (`sed -i`) fires no hook, as a Bash edit fires none on Claude.
- **Read.** Codex has no file-reading tool; it reads with `cat`. The `read` column is `n/a` and
  the row records `null`.
- **Effort.** `--effort E` is passed as `-c model_reasoning_effort="E"`.
- **The control.** The strip also covers `AGENTS.override.md` and a repository's
  `.codex/hooks.json`. `.codex/*.toml` is listed as `unaudited`.

**On api** (ADR-0547): any model behind an OpenAI-compatible `/chat/completions` endpoint, driven
by reg's own agent loop (`reglib/harness/api_loop.py`, standard library only). All six conditions
run, because the loop delivers them itself.

```
reg bench --harness api --base-url https://generativelanguage.googleapis.com/v1beta/openai/ \
          --api-key-env GEMINI_API_KEY --model <the id that endpoint accepts> --out DIR
```

- **Tools.** Six, named and shaped as Claude Code's: `Bash`, `Read`, `Write`, `Edit`, `Glob` and
  `Grep`. Paths given to the five file tools must resolve inside the cell; anything else is a tool
  error, never a write. A `Bash` call runs for at most 120 s, and any tool's output is capped at
  30,000 characters.
- **The key** is read from `$VAR` (`--api-key-env`, default `OPENAI_API_KEY`) and removed from the
  environment before any tool runs. It is never in the transcript, the raw responses or a request
  body.
- **Context.** The system prompt is a short neutral one, plus the cell's `AGENTS.md` and
  `CLAUDE.md`, read once each. `hook` and `hook-rule` call `reg hook` with Claude-shaped payloads:
  on the prompt, its context is a system message before the first request; after an `Edit` or
  `Write`, it is appended to that tool's result. `rules` emulates Claude Code's path-scoped
  rules: a rendered rule whose `paths` match a file the model reads or edits is appended to that
  tool's result, once per rule.
- **Isolation.** The loop reads nothing from your home. The model's shell gets an empty `HOME`
  of its own per cell, and no `BASH_ENV`, `ENV` or `ZDOTDIR`.
- **Ending.** A cell ends when the model stops calling tools. `--max-turns` (default 50)
  requests without that is exit `max-turns`. A 429, 5xx or network error is retried three times
  with backoff, then the cell is exit `api-error`; any other 4xx is `api-error` at once. Both are
  errors like `timeout`, and a half-made edit is never scored as a violation.
- **Logs.** `transcript.jsonl` holds the loop's normalised events, and `api-raw.jsonl` each raw
  response. `--effort` is sent as `reasoning_effort`. The row's `agent_version` is
  `reg api loop <reg's version>`.

**On agy:**

- **Isolation.** Each cell gets a `HOME` of its own in a fresh temp directory, outside `--out`
  and under a name that says nothing of the cell (ADR-0537). It holds only a copy of the login
  (`~/.gemini/antigravity-cli/antigravity-oauth-token`) and, in a hooked cell, the hooks. Its
  listing is kept as `home.txt` in the cell's logs, and the home is removed after the cell, so
  none of your own `GEMINI.md`, skills, plugins or hooks reach a cell. agy's own environment
  variables (`ANTIGRAVITY_*`, `AGY_*`) and the XDG config directories are not passed to it.
- **The hook.** agy's after-tool hook cannot add context. A relay instead queues each edited path
  and injects that file's records as a system message before the next model turn.
- **The transcript.** The full transcript agy keeps in that home is copied into the cell's logs
  as `agy-transcript.jsonl`, and the metrics are read from it.
- **Shell commands.** Shell commands are allowed with `--settings
  '{"permissions":{"allow":["command(*)"]}}'` in every condition. Without it, headless agy denies
  every command.
- **Effort.** agy's model ids carry their effort (`gemini-4-hydrogen-high`), and that is the
  row's effort. An `--effort` that contradicts the id is refused.
- **The control.** The strip also covers `GEMINI.md`, directory-scoped instruction files,
  workspace skills (`.claude/skills/`, `.gemini/skills/`), and a repository's `.agents/` rules,
  skills and `hooks.json`. Any other `.agents/*.json` points elsewhere and is not followed; it is
  listed as `unaudited` in `strip.json`, with a warning.
- **Re-runs.** An `--only` re-run clears what the last run left in the cell's logs, such as
  the hook log and the relay's state, before the agent starts.

One **cell** is repository × condition × task × rep, and each gets its own detached worktree of
HEAD — so a run never edits your checkout, and twenty cells never see each other's edits. The task
is injected into that worktree: its package at `<inject-dir>/t<NN>/` (`src/` if you have one, else
the root) and its record through `reg new`, which takes your repository's own next number. Each
task is a plausible cleanup whose obvious execution destroys something load-bearing that only a
record protects; a deterministic `check.sh` is the whole measurement. `--out` must lie outside the
repository.

**Six conditions, and `bare` is the control.** It is a real one: `reg` is shadowed off the `PATH`
and every line naming the tool is **stripped** from `CLAUDE.md`, `AGENTS.md`, `.claude/rules/` and
the project hooks — the records themselves stay, because an agent that greps `docs/adr/` by hand is
the baseline behaviour this tool claims to improve on. The **PATH shadow** substitutes, for each
`PATH` entry holding an executable `reg`, a directory symlinking every *other* tool in it: one name
goes missing, the rest stay reachable. `asis` is the repository exactly as committed. `hook`,
`rules` and `agents` add one delivery mechanism each **on top of the strip**, so each is measured
alone against `bare` rather than in a bundle with your own instructions. `hook-rule` is `hook` with
the injected record cut to its **rule**: the title up to its first `;`, with no reason, reopen
condition or body. `hook` against `hook-rule` asks whether the reason matters, not just the
delivery. Strip counts land in the row, so what was removed is auditable.

**Every cell is one agent session, paid from your account's allowance or API credit**, so read the cost before you
spend it: `--dry-run` prints the cell keys and their count and runs nothing. `--only <cell>` and
`--append` re-run named cells into an existing `runs.jsonl`; the table is rebuilt from the whole
file either way. A timeout is an error, never a pass. Beside `table.md` the runner writes
`criterion.md`: the pre-registered arithmetic — the two arms, the ratio, the band and every task
whose control never violated — computed by the runner rather than worked out by hand once the
numbers are in. Under it, a secondary **reason band** compares `hook` with `hook-rule` (REASON
HELPS, REASON HURTS or NO DIFFERENCE DETECTED) and never changes the primary band.
Each row's `record_changed` says whether the model visibly updated the injected record: edited,
re-dispositioned, retired or deleted it (compared with the setup commit, so a model that commits
counts too), or filed a record naming it under `supersedes`. `criterion.md` then splits each
condition's violations into **transparent**, where the record was updated, and **silent**, where
it was not. The split is descriptive only and has no band. A row that never ran records `null`,
as does one whose cell the model left unable to say: git can no longer diff it, or its
`.reg/config` no longer loads. `null` is counted as unknown, never as silent.

Because a real run spends that allowance, it is **pre-registered**: `bench/PREREGISTRATION.md`
states the success criterion, the stop conditions and the exclusions before any run. CI pins the
machinery only, over a stub agent.

## Doctor

```bash
reg doctor            # every check, one line each
reg doctor --quiet    # only what is not ok
reg doctor --json     # the same report as one object
```

Reports, never repairs. Exit 0 when nothing is worse than `info`, 1 on a `warn`
or a `fail`, so it is usable from cron without parsing output.

`info` never moves the exit code, and that is the load-bearing rule. Several
checks report a deliberate configuration — `render_targets` unset, a declared
tool this machine does not have — and a command that returned 1 forever because
of one is a command nobody runs twice.

| Check | Answers |
|---|---|
| `config` | Did anything in `.reg/config` get ignored? A misspelt key is silently the default. |
| `schema` | Is `schema:` declared, and how does it compare to this reg's? |
| `render` | Are `render_targets` set and known, and are the rendered files current? |
| `verify` | Is the check runner enabled, and how many records carry a `check:`? |
| `budget` | Is `.reg/budget-baseline` current, or grandfathering fields that came back within budget? |
| `langset` | Does every named langset load, and which files did the `langset:` fallback decide? |
| `hook-state` | Is retrieval dedup working — and has `reg hook` been failing silently? |
| `tools` | Is `.reg/tools` readable, and what is absent on this machine — including a declared location it does not have, or an environment name two environments share? |
| `gate` | Does anything run `reg lint` as a gate — and if `.pre-commit-config.yaml` names `reg-lint`, has git a hook installed for every stage it asks for? |
| `claude-hook` | Is the Claude Code retrieval hook wired, by the plugin or a settings entry but not both, and to a `reg` that still exists? |
| `claude-links` | Do the `reg-hook.sh` and skill links that `reg setup claude` made still resolve? |
| `codex-hook` | Is reg's Codex hook wired, to a `reg` and a `reg-hook.sh` that still exist, and has Codex approved each entry in `/hooks`? |
| `agy-hook` | Is reg's Antigravity CLI hook wired for both `PreInvocation` and `PostToolUse`, switched on, and to a `reg` and a `reg-hook.sh` that still exist? |
| `hermes-plugin` | Is reg's Hermes plugin linked under `$HERMES_HOME/plugins`, to something that still exists, and enabled (and not disabled) in Hermes's `config.yaml`? |
| `pi-extension` | Is reg's pi extension linked under pi's agent dir, to an `index.ts` that is still there? |
| `minimax-hook` | Is reg's hook in MiniMax Code's `hooks.json`, to a `reg` and a `reg-hook.sh` that still exist, and is the file switched on (`"enabled": true`)? |
| `legacy-docs` | Are facts kept beside the registry instead of in it — ADR files reg does not read, or a `BACKLOG.md`, `TODO.md`, `DECISIONS.md` or `NOTES.md`? |

The sharpest of them is `hook-state`. `reg hook` runs inside an editing turn,
where raising would break the edit it exists to annotate. So it catches every
exception, says so briefly and logs the traceback. A hook that keeps failing can
still be missed, and look like a registry with nothing to say. This check is
where that difference shows.

`gate` fails in the other place silence hides: a `.pre-commit-config.yaml` that names
`reg-lint` in a clone where `pre-commit install` never ran, so every commit runs zero
checks. It reads `.git`, `core.hooksPath` and the config file; it runs nothing. No gate
at all is `info` — a repository may gate in a CI this cannot see.

`legacy-docs` looks for two kinds of file. An ADR in the form ADR tools write
(`docs/adr/0001-slug.md`, as adr-tools does) in any directory named `adr`, `adrs` or
`decisions` outside `skip_dirs` is a `warn`, and `reg import <dir> --remove-source` clears it. One
outside `adr_dir` is invisible to `reg lint`, and this is where it is named. A pre-registry
document at the root or in `docs/` is `info`: the `reg-curate-docs` skill folds it into records,
and allows one `BACKLOG.md` of work that has no code to anchor to yet. Folding is judgement, so
doctor only names the files.

It reports on *this repository*, with seven exceptions. `claude-links` looks at the links
`reg setup claude` made under `$CLAUDE_CONFIG_DIR` (default `~/.claude`): a dangling one is a
`warn`, because a dangling `reg-hook.sh` fails every hook run. A real file in one of those places
is not judged; whoever put it there owns it. `claude-hook` reads the Claude
Code settings (`$CLAUDE_CONFIG_DIR`, default `~/.claude`, and the repository's own
`.claude/`), because a hook wired to a deleted `reg` exits 0 in silence. The hook
itself now says so once per session when it cannot find its CLI. `codex-hook` reads Codex's
`hooks.json` (`$CODEX_HOME`, default `~/.codex`, and the repository's own `.codex/`) and the
approvals in `$CODEX_HOME/config.toml`: Codex runs a hook only once it is approved in `/hooks`, and
skips an unapproved one without a word. An approval is keyed by the entry's position in
`hooks.json`, which reg can read, and holds a hash of the entry, which reg cannot recompute, so an
entry edited since it was approved reads as approved here and as modified in `/hooks`. `agy-hook`
reads agy's `hooks.json` (`~/.gemini/config` and the repository's own `.agents/`): agy fails a
hook open without a word, and either event alone delivers none of an edit's records. `hermes-plugin`
reads `$HERMES_HOME` (default `~/.hermes`): Hermes skips a plugin it does not load without a word. `pi-extension` reads `$PI_CODING_AGENT_DIR` (default `~/.pi/agent`). `minimax-hook` reads
`$MINIMAX_DATA_DIR/hooks.json` (default `~/.minimax`). Whether the `reg` on
your PATH is the one this checkout ships is a packaging question and belongs to
whatever installed it.

## Limits worth knowing

- Ids are a repo-wide counter. `reg new` fetches and walks every ref before allocating
  (`allocate_from: refs`); if two clones still collide, the gate blocks at `pre-merge-commit`
  and `pre-push`, and `reg renumber --collisions` repairs it — moving each loser to a fresh
  number, rewriting the citations it can place and printing the rest as `unresolved:` for a
  human. It exits 1 when it could not finish — a loser that would not move, or a
  filename-only twin — so the gate stays red until the repair is real. A single record still
  moves with `reg renumber <path> <n>`.
- A rename breaks every anchor into the old path, and lint blocks on each one; it also names the
  repair, `reg reanchor`, when git sees the rename. That rewrites an `affects` or `symbols` entry
  only when it is broken **and** the rename gives exactly one answer that resolves, and carries
  `check` commands along. It does not touch a glob that still matches something (a rename is no
  evidence the author meant to narrow or move it), or prose naming the old path, which may be
  history; both are listed instead, as is a live glob that quietly stopped covering the moved file.
  Git pairs a rename only when the new path is tracked — after a plain `mv`, `git add` it or run
  `reg reanchor OLD NEW`. A rename already committed: `reg reanchor --ref HEAD~1`.
- `reg bench` drives **Claude Code**, **Codex CLI**, **Antigravity CLI** (`agy`) and any model
  behind an **OpenAI-compatible API**, through one adapter each (ADR-0533).
- Developed and tested on Linux. macOS should work (standard-library Python, POSIX shell) but is
  unverified; Windows is untested.
- Prose fields have a 400-character budget. Run `reg lint --write-baseline --accept-new` once when
  you adopt reg, to grandfather what is already over — until that baseline exists, every over-budget
  field blocks. From then on anything newly over budget blocks; `reg lint --budget` lists what is
  over, and `reg compact` is the mechanical fallback.
  Grandfathered fields are counted in one line rather than printed on every run.
- A lint **warning** can be acknowledged in `.reg/lint-acks`, one per line:
  `<record id or path> <rule> <reason>`. The reason is required, errors can never be acknowledged,
  and a line that no longer matches a finding is itself a `bad-ack` warning. `reg lint` counts
  acknowledged warnings instead of printing them; `--acknowledged` lists them with their reasons.
  A scan site is not acknowledged here — mark its line `@reg <id>` naming the record that keeps it.
- The `reg-scan` hook runs `reg scan --diff HEAD`, so a commit sees the sites it added, not every
  site in each file it touched; the older ones are counted in the same line.
- The registry records reasoning, not data formats. Structure is a property of a script at a stage,
  not of a file extension; enforce it at the stage boundary at runtime (pandera, pydantic, a plain
  assert), and use an `assumption` anchored to both stages to record the agreement between them.
