# Record schema

One record is one fact, in one file: `<KIND>-<NNNN>-<slug>.md`.

`decision` records live in `docs/adr/`; every other kind lives in `docs/registry/`.
Both directories are configured in `.reg/config` and share **one repo-wide counter** —
if `FLBK-0008` exists, nothing else is `0008`. That is what makes a bare `@reg 0008`
marker unambiguous, and what keeps a re-kind cheap: the file is renamed, the number
never moves. **The number is the identity; the prefix is an affordance for humans.**

## Fields

| Field | Required | Notes |
|---|---|---|
| `id` | yes | `FLBK-0008`. Allocated by `reg new`; permanent, never reused |
| `kind` | yes | `fallback` · `assumption` · `decision` · `deferred` · `constant` |
| `title` | yes | One line, in the indicative |
| `disposition` | yes | **No default.** Per-kind vocabulary below |
| `area` | no | What the work is: one name from `areas:` in `.reg/config`, for any kind. Where that list exists, lint warns about an open record without one (`missing-area`) and refuses a name off the list (`unknown-area`). Not in the hook's output |
| `affects` | yes | List of globs, at least one. `*` stops at `/`; `**` crosses. Must not enter a skipped directory — except `.reg/config` and `.reg/tools`, see below |
| `created` | yes | `YYYY-MM-DD` |
| `updated` | no | `YYYY-MM-DD`: the last time `reg set` or `reg supersede` changed the record. Never written by hand and never backfilled, so an absent `updated` means *no command changed it* — `reg query --changed-since` counts such a record as unknown rather than guessing |
| `reason` | conditional | Why it is kept / why it will not be fixed |
| `reopen_when` | conditional | What would falsify the decision — a claim, in prose. A command goes in `check` |
| `check` | no | A command (`bash -o pipefail -c`) or a script path in the repository. Exits 0 when the reopening condition has occurred, 1 when not; anything else is an evaluation failure. Read-only; must not acquire credentials the caller did not knowingly provide. Run only by `reg verify`, never by lint or the hook; never injected |
| `superseded_by` | conditional | The decision that replaces this record. Required by `superseded`; beside any other disposition it means *replaced in part* — the record stays in force. Written only with its other half, by `reg supersede` or `reg new --supersedes` / `--superseded-by` |
| `supersedes` | no | List of the records this decision replaces — the other half of each `superseded_by`. Lint refuses either half without the other (`supersede-asymmetric`), a record naming itself, a successor that is not a decision, and a loop; a chain is fine |
| `value` | for `constant` | The literal value |
| `symbols` | no | `path.py::name` (or `Class.method`), AST-resolved for Python, definition-matched for shell. Same skip rule as `affects`. Narrows hook delivery: an edit of that file details the record only when it touches one of the named symbols |
| `pattern` / `pattern_gloss` | no | A global pattern id **and** a one-line restatement |
| `owner` / `since` | no | For `disposition: in-progress`. `since` is `YYYY-MM-DD`, stamped by `reg set` (and `reg new`) on entering `in-progress` and removed on leaving it |
| `imported` | no | `YYYY-MM-DD`, written by `reg import`. Present until triage; softens `no-anchor`, `missing-falsifier` and a missing `affects` into one `import-incomplete` warning |
| `legacy_id` | no | The id this record had in the imported directory, set only when the import had to renumber it |
| `legacy_status` | no | An imported status reg has no disposition for, e.g. `deprecated`, `rejected`, kept verbatim; the record is `proposed` |

## Dispositions

**`fallback`, `assumption`, `constant`**

| Value | State | Requires |
|---|---|---|
| `eliminated` | closed | — · removed; the code now fails loudly |
| `guarded` | closed | — · still there, but something detects and reports it |
| `accepted` | closed, **live risk** | `reason` + `reopen_when` |
| `unreviewed` | open | — · recorded, nobody has judged it |
| `in-progress` | open | — · investigated; evidence is in the body, the decision is not made |

**`deferred`**

| Value | State | Requires |
|---|---|---|
| `open` | open | — |
| `in-progress` | open | — (`owner` / `since` optional) |
| `done` | closed | `reopen_when` — closing without a falsifier is how a finding returns |
| `wontfix` | closed | `reason` |

**`decision`**

| Value | State | Requires |
|---|---|---|
| `proposed` | open | — |
| `accepted` | closed | — |
| `superseded` | closed | `superseded_by` — replaced; removable with `reg retire` |

`reg import` maps a foreign `status:` onto this vocabulary: absent or `accepted` → `accepted`,
`proposed` → `proposed`, `superseded by X` → `superseded` with `superseded_by`. Anything else —
`deprecated`, `rejected` — lands as `proposed` and keeps the original word in `legacy_status`;
adding a disposition for a word one importer meets would be a schema change for one caller.

`in-progress` is the one genuinely time-bounded state, so it is the only disposition that
carries a date: a long-held `in-progress` is *flagged stale* — `reg query --stale [DAYS]`
(default 30) lists it, and `reg query --summary` counts it. One with no `since` is listed
as stale too: undated is not fresh. That is an annotation, never a review cycle.

## Frontmatter is a strict YAML subset

Only `key: value` and `- item` lists. Values are always strings.

```yaml
---
id: FLBK-0008
kind: fallback
title: "Consumers default to a panel nothing writes"
disposition: accepted
reason: Phase-1 tool, not on any current path
reopen_when: The phase-1 loader was touched after this record
check: "test -n \"$(git log --since=2026-08-27 --format=%h -- src/07b_*.py)\""
affects:
  - "src/07b_*.py"
symbols:
  - "src/io/loaders.py::parse_panel"
pattern: P-0007
pattern_gloss: self-consistent default no real invocation uses
created: 2026-08-27
---

What it hides, blast radius, what was done. Twelve lines, not sixty.
```

Refused, deliberately: nested mappings, flow collections (`[a, b]`, `{a: b}`), block
scalars (`|`, `>`), anchors, tags, inline comments, duplicate keys, tab indentation.
Quote any value containing `: `, a leading YAML sigil, a leading or spaced `#`, or a
quote at either end — `reg new` quotes all of these for you. A parser that guessed
would produce a record that silently means something other than what it says — the exact
failure this registry exists to prevent.

The `check` above decides the claim beside it: it exits **0** only if `src/07b_*.py` has a
commit since this record's `created:` date, **1** otherwise, and anything else (2, 127, a
timeout) is an evaluation failure — `reg verify` reports that as `UNEVALUABLE` rather than
as "holds". A command that cannot come back both ways is not a check — the older form,
`git log -1 --oneline -- src/07b_*.py | grep -q .`, exits 0 whenever the file has any
history at all.

`pattern_gloss` is required whenever `pattern` is set, so the record still stands alone
if the global pattern is later rewritten or removed. `reg query --pattern P-0007` finds the
other records citing the same shape.

## Skipped directories, and the two paths that escape them

Some directories are outside every registry inspection path: the built-in list (`.git`, `.venv`,
`node_modules`, `dist`, `build`, `.reg`, and the rest of the usual junk) plus whatever a repository
adds with `skip_dirs` in `.reg/config`. Nothing there is scanned, and an `affects` glob or a
`symbols` path that enters one is a **blocking** lint error.

**The built-in list is additive only.** `skip_dirs` adds names; there is no key that subtracts one,
and this is deliberate — an escape hatch per directory would make "is this path inspected" a
question with a different answer in every checkout.

The one exception is not a knob but a fixed pair. **`.reg/config` and `.reg/tools` (and anything
under the latter) may be ANCHORED to**, while staying unscanned — as literals, or through a pattern such as
`.reg/*` that covers one of them. Scanning and anchoring are
different questions: nothing in `.reg` is source a Class 2 heuristic should read, but those two
files are *configuration*, and a setting is exactly the kind of thing a decision gets made about.
Before this, the argument for a `skip_dirs` entry or a tool declaration could only be recorded
somewhere that does not govern it, and `reg query --file .reg/config` answered with nothing.

## Files that are not code: `scan_exclude`

A third boundary, narrower than both above. `scan_exclude` in `.reg/config` is a list of globs
(the `affects` grammar) naming files **no advisory pass reads as code** — `reg scan`, `tool flags`,
`tool discover` and the hook's tools block all skip them. Everything else about the file is
unchanged: it exists to `dangling-glob`, a record may anchor to it, and the marker lint still reads
it. It exists because `langset:` answers only one question — what an extensionless, shebang-less
file *is* — and one answer cannot be right for a repository's `.bashrc` and its `.gitkeep` at
once. `skip_dirs` cannot express that (a skipped tree is outside anchoring and lint too), and
neither can a langset (it decides by extension).

The shipped default is `docs/help/**` and `**/.env`: the capture tree is reg's own output, and a
`.env` is the one file whose scanned *lines* a finding would print, secrets included. A written
key replaces the default rather than extending it, so `init` writes both entries out and a repo
that adds its own restates them.

## Rendering for other harnesses: `reg render`

The hook delivers records on edit, but only in Claude Code. Every harness has a native
path-scoped rules mechanism that fires when a matching file is read or in context — Claude
Code `.claude/rules/*.md` (`paths:`), Cursor `.cursor/rules/*.mdc` (`globs:`), GitHub
Copilot `.github/instructions/*.instructions.md` (`applyTo:`) — and `reg render` compiles
every **live** record (disposition not in `hook_hide_dispositions`) into one such file per
target, carrying the same compact piece the hook emits and the record's `affects` (plus the
path half of `symbols`) as the pattern field.

| Key | Default | Means |
|---|---|---|
| `render_targets` | *(none)* | `claude`, `cursor`, `copilot`, `agents`, or a name `render_define` declares; any subset. `reg render` writes them; `reg render --check` reports drift and exits 1; the blocking pre-commit hook runs the check |
| `render_define` | *(none)* | Targets reg does not ship, as `"<name>=<style>:<path>"`. The style is a shipped shape — `claude` (a `paths:` list), `cursor`, `copilot`, or `index` — and a per-record path puts `{id}` in its file name: `"cline=claude:.clinerules/reg-{id}.md"`, `"gemini=index:GEMINI.md"`. A malformed entry is ignored and named on stderr |

`agents` (and any `index` style) is not one file per record: it is **one managed block** in
`AGENTS.md`, between `<!-- reg:index:begin -->` and `<!-- reg:index:end -->`, listing each
anchor and the ids of the live records on it, and one line telling the agent to record a new
durable fact with `reg new` rather than in a `BACKLOG.md` or `TODO.md` (ADR-0494). It is for
harnesses that read one instruction file and have no path-scoped rules. Everything outside the block is the author's and is kept
byte for byte; an edit there is never drift. The file is created if it does not exist, and never
deleted. Such a file is read **whole, every session**, so measure the block before enabling it.

`claude` beside the Claude hook no longer delivers a record twice. On an `Edit`, which Claude
Code refuses without a prior `Read` of the file, the hook **stands down** for every record whose
`.claude/rules/reg/<id>.md` is present and exactly current, because that Read loaded it; it names
those ids in one line instead. `Write`, a prompt naming a path, and a stale rules file get the full
delivery. What the rules files do not get is the hook's budget: a Read loads every matching rule
whole.

The output is derived **and committed**: it has to reach clones and harnesses that never run
`reg`. Every per-record file carries a marker comment; `render` removes only files carrying it.
Claude Code caps **one rule's** `paths:` at 1,000 brace-expanded patterns (a pattern with no
braces does not count) and uses an over-budget pattern unexpanded, so the rule stops matching —
`render` names any rule past it.

## Retrieval budgets (`.reg/config`)

Five keys govern what the **hook** injects — never what `reg query` shows. `query --file`
is the explicit read: it always prints every record anchored to the path, whole and
uncapped. These bound the retrieval that nobody asked for.

| Key | Default | Means |
|---|---|---|
| `hook_budget` | `4000` | Bytes of record *detail* the hook may spend across **all** paths in one payload. `0` disables the cap. Tails are emitted past it, deliberately — a budget that can hide the existence of a governing record is mis-specified |
| `hook_field_cap` | `240` | Characters of any one prose field (`title`, `reason`, `reopen_when`, `pattern_gloss`) before it is clipped, at render time. Stops one verbose record starving every file listed after it. `0` disables |
| `hook_min_per_file` | `1` | Guaranteed **rounds** of the round-robin fill. One round is one record for *every* path in the payload, so `1` is the promise that no file in a payload is silently absent. These rounds are emitted past `hook_budget`, deliberately |
| `hook_max_paths` | `8` | Paths a `UserPromptSubmit` may look up, in prompt order. Each kept path costs at least one floor round, so this is what makes `hook_budget` a cap rather than a floor. The tail names the dropped files; within a session an unchanged drop set is stated once. `PostToolUse` names one path and is never capped. `0` disables |
| `hook_hide_dispositions` | `superseded eliminated done wontfix` | Dispositions **retired** from the detailed section. They are still named in the tail as `N retired: ID[disposition]` — a settled record has to stay visible, it just must not spend budget a live one needs |

A value written in one of the five above and not readable as a whole number is **refused**,
not reverted: `reg` names the key, quotes the value and stops. `hook_budget: 8ooo` used to read
as 4000 with no note anywhere, so `reg doctor` reported "every key understood" over tuning that
had silently reverted. An **absent** key still takes its default — that is the path every
registry configuring none of these is on, and it is untouched. Same rule for `record_dirs` and
`adr_dir`: a directory either one names and the repository does not have is refused, because
`Store.load` skips a directory it cannot find and one mistyped path read as `0 record(s), no
findings` at exit 0. Running without an ADR directory is still supported and is spelled
`adr_dir:` with nothing after it — the test is on the value, so an empty one names nothing to
be wrong about, and an absent key takes the default unchecked like any other. See ADR-0347,
and ADR-0314 for `schema:`.

Six more keys are not budgets and belong here only because nothing else documents them:

| Key | Default | Means |
|---|---|---|
| `langset` | `python` | The Class 2 ruleset for a file with **no extension and no recognisable shebang**. Everything else is decided by extension, then by shebang; this is the last word and the only thing the key does. `reg init` writes the shipped langset naming the most files in the tree by extension, and `python` only when none does; `reg init --langset <name>` overrides it. A repository's own rules go in `.reg/langsets/<name>.conf`, which overlays the shipped set by rule id |
| `areas` | *(none)* | The areas of work a record's `area` may name, in lowercase letters, digits and hyphens. An unusable or repeated entry is refused, and so is `none`, which `reg query --area none` uses for the records without one. Without the key, `--area` is refused and lint says nothing about areas (ADR-0594) |
| `langset_ext` | *(none)* | `".<ext>=<name>"` entries registering a langset by extension; config wins over the shipped table. Rules live in `.reg/langsets/<name>.conf`, which needs no shipped twin |
| `langset_comment` | *(none)* | `"<name>=<opener>"` entries, repeatable, naming a langset's full-line comment openers so a commented-out line is not a site |
| `tools` | `auto` | The external-tool subsystem (`reg tool`, `TOOLS.md`). `auto` is active only when `.reg/tools` exists; `off` switches it off even where the manifest does — the subsystem is never imported, `reg tool` exits 2 with the reason, and `lint` skips its four tool rules. Only `off` is read: any other value, a typo included, is `auto`, because a misspelling must not silently disable a rule the repository relies on |
| `allocate_from` | `refs` | Where `reg new` — and `reg renumber --collisions`, which allocates each moved loser the same way — looks for the highest number: `refs` fetches and walks every local and remote-tracking ref; `local` reads this tree only. Never fatal, and allocation never needs the network: a fetch that failed or timed out still walks the refs on disk, and no `git` (or a ref walk that fails) falls back to the local tree — one stderr line says which. A repository with **no remote** prints nothing: its refs on disk are all its refs, so the walk is complete and there is nothing to warn about. `REG_ALLOCATE_FROM=local|refs` in the environment overrides the file value for one invocation and is never written back: a runner allocating inside a worktree it does not own (`reg bench`) must not leave a config diff in the tree it is measuring |

Retrieval order is fixed and not configurable: **open** records first, then closed ones
that are still a **live risk** (`accepted`), then everything else — **newest first**
within each tier. Recency is the best single proxy for relevance to the edit being made,
and a decision nobody has taken yet outranks any settled one.

Within one session the hook does not repeat itself: it remembers, per `session_id`, which
record ids **at which file stamp** it has already shown for a path, so a record whose text
changes mid-session is delivered again and everything else stays deduped, and a second
edit to an unchanged file gets
the header plus `(unchanged since last edit; reg query --file <p> to re-read)` — never
silence, which would read as "no record governs this". A path the **budget truncated
rotates**: the session remembers which ids it has detailed for that path so far, and the
next edit of the file fills only from the ones not yet shown, newest first (the shown ones are
named in the tail, not re-detailed) — so a file
with more records than the budget holds is read whole over a few edits, not re-offered
from the top on every one. The tail on a truncated path says so:
`read any with: reg query --file <p>; the next edit of this file details the rest`. Once
every live record has been detailed the path becomes a pointer like any other; the shown
set is kept, so a record added later leads and the ones already seen follow it. Without a
`session_id` there is no state, no rotation and no such promise — the hint then names only
the explicit read.

The state is a cache under `${XDG_RUNTIME_DIR:-$TMPDIR}/reg-hook/`, and it is used only
when that directory is owned by the current user with no group or other permission bits —
the `TMPDIR` fallback is a shared namespace, and a `reg-hook` someone else left there
could otherwise decide that a path is "unchanged". If it cannot be read, written or
trusted there is simply no dedup, never an error.

Three environment variables, all off by default:

| Variable | Effect |
|---|---|
| `REG_HOOK_NO_DEDUP=1` | Every invocation answers in full, as if the session had never been seen |
| `REG_HOOK_LOG=<file>` | Append one TSV line per invocation: `ts  session_id  event  path  ids_shown  ids_tail  bytes`. Empty cells are written `-`; `bytes` is the size of the injected context. Silent invocations are logged too, with `-` and `0` |
| `REG_TRACE_LOAD=1` | `Store.load` writes one line, `reg: store loaded <root>`, to stderr. It is how a test tells "exited 0 having read nothing" apart from "read every record and found none" — a hook payload naming only files outside the repository must return *before* the load |

### The budget is a ratchet

`.reg/budget-baseline` (committed) lists `<id> <field>` pairs that were already over `field_budget`
when the rule arrived. Those warn (`field-too-long`). Any other over-budget field is the **error**
`field-too-long-new`. `stale-baseline` warns when an entry no longer names an over-budget field;
`reg lint --write-baseline` prunes it, and only `--write-baseline --accept-new` can add entries —
which is the adoption step: nothing writes the baseline for you, so run it once when you adopt the
rule, and until the file exists every over-budget field is the error rather than a warning.
`reg lint` prints one summary line; `reg lint --budget` the full list; `reg compact` the fallback.
`reg lint --budget` is a boolean listing, unlike `--budget N` on `reg query` and `reg hook`, which
are byte caps.

**The body budget** (`body_budget`, words, default 250; `0` turns it off) counts a record body's
words outside fenced code. It shares the baseline file, as `<id> body` entries, but is only ever a
warning: `body-too-long` for a grandfathered body (counted, not printed), `body-too-long-new` for
any other. A long body is usually history — dated corrections, measurements of how it was found —
that git already keeps.

### Tombstones

`.reg/tombstones` (committed) holds one tab-separated line per record `reg retire` removed: id,
removed date, disposition at removal, path, replaced-by (or `-`), title. Allocation never reissues
a tombstoned number; a prose citation of the id still resolves; an `@reg` marker naming it is still
`dangling-marker`, and a `superseded_by` naming it is `supersede-removed`. A line that cannot be read
is `tombstone-unreadable` and stops `reg new` from allocating; a live record holding a tombstoned
number is `tombstone-collision` (and a retire interrupted between its two writes is reported as
one: run `reg retire ID` again). A second line for one id is `tombstone-duplicate`. `reg show ID`
on a removed id prints the line and the git command that recovers the text.

Two branches that each retire a record both append to the file, which git reports as a conflict.
The lines are independent, so let git keep both:

```
# .gitattributes
.reg/tombstones merge=union
```
