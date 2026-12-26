---
name: decision-registry
description: Record and retrieve durable engineering facts — silent-degradation sites (fallbacks), assumptions, decisions, deferred work and magic constants — as one-fact-per-file records anchored to the code they govern, using the `reg` CLI. Use when adding or changing a fallback, `except:`, `|| true`, `2>/dev/null`, a default value, a retry or a best-effort branch; when making a decision that is hard to reverse; when deferring work knowingly; when hardcoding a constant; when asked why the code does something surprising; or when starting work in an unfamiliar file and you want to know what already governs it.
license: Apache-2.0
author: telharrar
compatibility: Requires the reg CLI on PATH (Chesterton, Python 3.10+), e.g. uv tool install git+https://github.com/telharrar/chesterton, and a shell to run it.
metadata:
  hermes:
    tags: [adr, decision-records, fallbacks, code-review]
    category: software-development
    requires_toolsets: [terminal]
---

# Decision registry

A record is **one fact, in one file, anchored to the code it governs.** The point is
retrieval: the reasoning reaches you when you touch the file, instead of sitting in a
document nobody can load.

## Before you change unfamiliar code

```bash
reg query --file path/to/file.py      # every record anchored there, all kinds
reg query --file src/                 # a directory or a glob ('src/*.py') works too
```

With no shell but the `chesterton` MCP tools, `records_for_file` gives the same answer
(pass the lines you will change to narrow it), and `show_record` reads one whole.

Do this when something looks wrong, redundant or over-complicated. A surprising
construct is usually load-bearing, and the record says why. If there is no record and
you *establish* why, write one — that is the cheapest moment it will ever be.

## The doctrine

1. **Prefer a loud failure.** A guard that stops is worth more than a fallback that
   continues. Reach for `if not X: raise` before `except: pass`.
2. **A degradation you keep is a recorded object** — with a disposition and a falsifier.
3. **Never write an empty artifact "for downstream compatibility."** An absent file is
   countable; an empty one is indistinguishable from a real negative result.
4. **Never coerce "unknown" to a number.** Leave it blank. Absent evidence is not
   evidence of absence — that conversion is how a pipeline reports a confident zero.
5. **Never invoke a tool with a flag you have not read this session.** A misremembered flag
   may be silently accepted and mean something else. Read the capture; it costs seconds —
   see `TOOLS.md`.
6. **Never parse a file you have not looked at.** A misparse is silent and returns a
   confident wrong answer — the input-side twin of coercing unknown to a number. Look at
   the bytes before you write the reader, and assert the shape you relied on at the
   boundary where you relied on it.

## Writing a record

`disposition` is **required and has no default.** That is the mechanism, not red tape:
a register with a disposition column drives elimination, one with only a severity column
drives accumulation.

**First, ask whether it earns a record at all:** would an editor — a person or an agent —
plausibly make a harmful change without it, and does no comment at the site and no test already
carry the reason? If a test pins the behaviour and a comment explains it, the record adds nothing
the editor does not already meet. A bug you fixed belongs in its regression test and the
CHANGELOG, not in a record. `eliminated` is for a removed fallback someone is likely to put back.

```bash
# You are keeping it. You owe a reason AND a falsifier.
reg new --kind fallback --title "Retry on transient EIO from the network filesystem" \
        --affects 'src/io/*.py' --disposition accepted \
        --reason "transient FS error, retry is the correct response" \
        --reopen-when "A retry hides a persistent I/O failure after all attempts fail"
```

Once a record does earn its place, never make writing it expensive. If you are unsure of the disposition, use `unreviewed` —
it is honest and countable. Once you have *investigated* but not yet decided, move it to
`in-progress` and put the evidence in the body: those are different states, and collapsing them
costs the next person the whole investigation again.

**Where `.reg/config` lists `areas:`, give each new record one with `--area`.** Choose it by what
the work is, not by where the code lives: a licence question about a dependency is licensing, even
though it is anchored to the file that imports it. If none fits, leave it out and say so; do not
add a name to the list yourself. Reviewing the list and labelling older records is part of the
`reg-curate-docs` skill.

**Open the record before you start the work, not after.** A record written first is the place the
evidence accumulates; one written afterwards is a summary of what you already stopped thinking about. Keep
it short: the claim, the evidence a reader needs, and nothing about how you got there — git has the
history, and `body_budget` (250 words) warns past that.

**Change a record with `reg set`, never by hand.** It re-applies the rules `reg new` does, and a
close must be handed the fields its new disposition requires — an open TODO's `reopen_when` says
how to close it, which is the wrong falsifier once it is closed. `--keep FIELD` lets a held value
stand when it still holds; `--dry-run` prints the diff.

**Correct a body with `reg set ID --replace-body OLD NEW`; never rewrite it, and never append a
dated "Correction" section — replace the paragraph that went stale.** OLD must occur
exactly once in the body, NEW may be empty, and the flag repeats. A correction keeps the record's
conclusion: a typo, a broken path, a wrong number. A different conclusion is a new record and
`reg supersede`, and a title never changes. The `TODO: …` line `reg new` writes when given no
`--body` is reg's, not yours: `reg set` drops it once the body has text of its own.

**A supersession is `reg supersede OLD NEW`**, which writes `superseded_by` on OLD and
`supersedes` on NEW; `--partial` keeps OLD in force when NEW replaces only part of it. Writing
a replacement from scratch, `reg new --kind decision … --supersedes OLD` does both at once.

**Before retiring, rewording or renumbering a record, run `reg refs <id>`.** It lists what
cites the record and its supersession chain -- the records whose prose goes stale with it.

```bash
reg set TODO-0042 --disposition done --reopen-when "The cache pruning regression test fails" \
        --check 'bash tests/test_cache.sh; rc=$?; case $rc in 0) exit 1;; 1) exit 0;; *) exit $rc;; esac' \
        --add-affects 'tests/test_cache.sh' \
        --append-body $'## Closed 2026-09-24\n\nPruned on every start; tests/test_cache.sh pins it.'
```

## Which kind

| Ask | Kind |
|---|---|
| Does it silently turn "we don't know" into an answer? | `fallback` (`FLBK`) |
| Is it a belief the code relies on that could be false? | `assumption` (`ASMP`) |
| A choice a future editor could credibly make the other way, hard to reverse? | `decision` (`ADR`) |
| Known-incomplete work? | `deferred` (`TODO`) |
| A magic value that needs explaining? | `constant` (`CONS`) |

Mis-filing is cheap by design — `query --file` returns every kind, so a record filed
under the wrong one still surfaces. Do not agonise; pick and move on.

**Not records:** a glossary term (that is `CONTEXT.md`, a glossary and nothing else);
narrative history (that is the project log); in-flight session state (that is a handoff
doc, which belongs outside the repo).

Those three, plus the rules file and the README, are the **only** documents a registry
repo needs. `BACKLOG.md`, `ASSUMPTIONS-AND-FALLBACKS.md`, `DECISIONS.md` and `TODO.md`
are pre-registry homes for facts the kinds above now own, anchored — keeping both means
one fact in two files, which is what drift is. **REQUIRED SUB-SKILL:** use
`reg-curate-docs` to route an existing repo's documentation into records, and on the
first run to migrate a repo that has no registry yet.

See [SCHEMA.md](./SCHEMA.md) for every field and every kind's dispositions.

## `reopen_when` — a claim, and optionally a check

Justifications are falsified by *events*, not calendars. `reopen_when` is the **claim**, in
prose — the sentence the hook delivers to whoever edits an anchored file. The command that
decides it goes in the optional **`check`**, which only `reg verify` ever runs:

```
reopen_when: The stage-1 script was touched after this record.
check: "test -n \"$(git log --since=2026-09-14 --format=%h -- src/07b_*.py)\""
```

The date is the record's own `created:`; `reg new --check '<cmd>'` does that quoting for you.
**Write a predicate that decides the claim.** A check exits **0** when the reopening condition
has occurred and **1** when it has not; anything else — 2, 127, a timeout — is an evaluation
failure, reported as `UNEVALUABLE` and never folded into "holds". The old form of this example,
`git log -1 --oneline -- src/07b_*.py | grep -q .`, decides nothing: it exits 0 whenever the
file has any history, so it would report REOPEN forever. For a suite that returns 0 on success and 1 on a failed assertion, swap only
those two statuses as in the cache example above. Preserve other failures. Shell negation
would turn a missing script into a reason to reopen. A check must be read-only and must not
acquire credentials the caller did not knowingly provide.

A date is the admission of last resort, and should be marked as one. This matters: a
deferral once read *"has not run since July and does not feed any current number"* — true
when written, falsified the moment someone ran it, and no review interval would have
caught that.

Every prose field (`title`, `reason`, `reopen_when`, `pattern_gloss`, `value`) has a 400-character
budget, and a field that newly exceeds it **blocks the commit** (`field-too-long-new`). The field is
the short form a reader acts on; the argument goes in the body. `reg lint --budget` lists what is
over; `reg compact <id>` is the mechanical fallback (it prints a worklist; `--apply` keeps the
field's first sentence and appends the full text to the body) — rewriting by hand is better. That
split is purely mechanical and can leave a first sentence that reads finished but is not: a real
`reopen_when` has compacted to *"Closed when the three install."* So **never run
`reg compact --all --apply` unattended** — read the worklist and rewrite each field by hand.

**Adopting reg where prose is already over budget:** run `reg lint --write-baseline --accept-new`
**once**, at adoption, to grandfather what is already there into `.reg/budget-baseline` (SCHEMA's
*The budget is a ratchet*). Until that baseline exists **every** over-budget field blocks, inherited
ones included, so the first commit after adoption cannot pass. Afterwards only newly over-budget
fields block, and `--write-baseline` without `--accept-new` only ever prunes.

## Retiring a record

A settled record that no longer guards anything is noise to every agent that greps the repo.
`reg retire ID` deletes its file and writes one line to `.reg/tombstones`: the number is never
reissued, prose that cites the id still resolves, and `reg show ID` says how to get the text back
from git. It refuses while an `@reg` marker or another record's `superseded_by` still names it.
Retire, rather than keep:

- a `done` TODO whose fix a test pins and whose lasting reasoning now lives in a decision or a
  comment;
- a superseded record whose successor carries the lesson (`--replaced-by` names it);
- an eliminated fallback once the code and a test make its absence plain.

Never `rm` a record by hand: its number would be reissued while old citations still name it.

## Anchors

`--affects` globs are **required** (at least one) — the only form that works for a file
that does not exist yet, or for an *absence*. `*` stops at `/`; use `**` to cross
directories. Optionally add `--symbol 'path.py::func'` (AST-resolved) and drop a
`# @reg 0008` marker at the site. Markers resolve by **number**, so they survive a
re-kind. `file:line` is unsupported — it rots to majority-wrong.

**A symbol narrows delivery, so name every function the record governs, or none.** In a Python
or shell file, a record that names symbols there reaches an edit only when the edit touches one
of them; an edit elsewhere in the file gets its id, not its text. A record whose rule covers the
whole file (any writer, any new subcommand) names no symbol in it. Anything the hook cannot
place (a Write, a deletion, an ambiguous edit, another language) gets every record on the file.

**After renaming a file, run `reg reanchor`** (`--dry-run` first). It rewrites the anchors the
rename broke, and lint names it when that is what its errors are. Never hand-edit N records for one
`git mv`; do read what it lists as unresolved or as a glob that no longer covers the moved file.

**Change an anchor with `reg set`, one entry at a time.** `--add-symbol` (it must resolve),
`--drop-symbol`, `--add-affects` and `--drop-affects` each name one entry exactly, and drops apply
before adds: a function renamed in place is `reg set ID --drop-symbol 'a.py::old' --add-symbol
'a.py::new'`, which `reanchor` cannot do because the file did not move. A drop is coverage that
goes, so drop only an anchor that is wrong, never one that is merely inconvenient.

**Never pick an ID by hand; `reg new` allocates it.** It **fetches from the remote before
allocating** (`allocate_from: refs`, the default; `local` switches it off), so a first `reg new` may
take a few seconds and a failed or timed-out fetch falls back to the local tree with one stderr line
saying so — it never prompts, never blocks and never fails over it. The counter is repo-wide across
every record directory, which is what makes a bare `@reg 0008` unambiguous — so one
prefix starting at `ASMP-0004` does not mean 0001–0003 are free. They belong to other
records. Numbers are never reused.

## One record, one fact

If a record needs a paragraph beginning "not fixed here…", "still outstanding…" or
"except for…", that is a **second record**, not a paragraph. Burying an open item inside
a closed record is how a defect gets re-discovered from scratch weeks later at full cost.
`reg lint` warns when a body names a file the record does not cover.

## Checking

```bash
reg lint                # structural checks; errors are unambiguous
reg lint --self-test    # proves every rule's failing path still fires
reg doctor              # how this registry is configured, and where it has drifted
reg query --open        # what still needs a human decision
reg query --open --area licensing   # by area of work, where .reg/config lists areas; `none` finds the unlabelled
reg query --stale       # in-progress for more than 30 days (or undated)
reg query --changed-since 2026-09-01   # changed by reg set/supersede, or created, since then
reg query --open --kind TODO --grep <word>   # filters combine; --summary counts them
reg scan <files>        # advisory: fallback-shaped code, never blocks (--diff REF: only new lines)
reg suggest <files>     # the reg new command each unrecorded site is missing; writes nothing
reg render --check      # rendered rules files are current (no-op without render_targets)
reg verify --changed HEAD~1   # run the checks of records anchored to what changed
reg verify --all              # run every check in the repository
reg verify --all --reuse-identical  # only when repeated commands can share one result
reg verify --print-only       # list the commands without running any of them
```

**`reg verify` is off until a repository turns it on.** A `check` is repository-supplied code and a
YAML field does not look executable, so the runner is disabled unless `.reg/config` says
`verify: enabled`; until it does, every selector above *prints* the commands, names the key and runs
nothing. Enabled, each command is echoed before it runs, under a timeout, with nothing written back
to any record. Four outcomes over three exit codes: `NO-CHECK` (the record is prose only) and
`HOLDS` are exit 0, `REOPEN` is 5, and `UNEVALUABLE` — a check that exited 2, died, or timed out —
is 4, so "we could not measure it" can never be read as "it holds".

**Two classes, and the difference is not strictness.** `lint` is structural — a duplicate ID, a glob
matching nothing, a marker naming no record. None of those has a second reading, so it blocks.
`scan` is heuristic: whether a `2>/dev/null` hides a real failure or correctly silences a probe is
*intent*, and intent is not in the text. Its false-positive rate is irreducible, so it counts and
exits 0. Don't ask for it to be tightened into a gate — the first wrong block teaches a suppression,
and suppression becomes reflex.

`scan` reports rarest rule first, because the common ones describe the language rather than a
finding. A line carrying `@reg <id>` is skipped: recording is the way to retire a site, and it costs
the same as suppressing it.
`reg scan --diff HEAD` reports only what a change added, and it is what the pre-commit hook runs.

**When the hook says your edit added an unrecorded fallback, answer it.** You just wrote the line,
so you are the one who knows why. If it is deliberate, fill in the drafted `reg new` command's
placeholders with the real title, reason and falsifier, run it, and add the `@reg <number>` marker
it names. If it is not, make the code fail loudly instead. Never file a placeholder or a made-up
reason to silence the ask: a record that says nothing is worse than no record. `reg suggest
[paths] [--diff REF]` prints the same drafts for code that already exists.

A lint **warning** you have judged and are keeping goes in `.reg/lint-acks` as
`<record id or path> <rule> <reason>`. The reason is the cost, as it is for a record, so never
write one to make output go away: fix the warning if you can, and acknowledge it only when
the finding is wrong about this case. Errors cannot be acknowledged.

If `.reg/config` names `render_targets`, run `reg render` after changing a record and commit the
files it writes; the gate refuses a commit whose rendered rules are stale.

### Excluding generated or installed trees

Extend the built-in directory exclusions in `.reg/config` when a repository contains generated,
installed or vendored trees that are not project source:

```yaml
skip_dirs:
  - vendor
  - installations
  - data
```

Entries are exact directory names, not paths or globs, and match at any depth. Built-ins such as
`.git`, `.venv`, `node_modules`, `dist` and `build` always remain active. Excluded trees are outside
one registry inspection boundary: whole-tree and explicit-file `reg scan`, marker lint, `query
--file`, and hook lookup all ignore them. An `affects` or `symbols` anchor that explicitly enters an
excluded directory is a structural `excluded-anchor` error; do not create records for code the
registry is configured not to inspect.

## Adopting reg on an existing ADR directory

`reg import docs/adr --dry-run` shows what would happen; `reg import docs/adr` does it. Every record
keeps its number unless a reg record already holds it; a source already in the decision directory is
renamed to `ADR-NNNN-slug.md` (git follows), while a source elsewhere is copied and removed only with
`--remove-source`. Imported records carry `imported: <date>`, which folds three findings — the
missing anchors, the missing falsifier, and the missing `affects` field itself — into one warning,
`import-incomplete`. Then, for each record in `reg query --imported`: anchor it (`affects:`), give it
a `reopen_when`, and remove `imported:`. A falsifier is never invented for you.

A status reg has no disposition for — `deprecated`, `rejected` — lands as `proposed` and the original
word is preserved verbatim in `legacy_status`: it is a status word rather than prose, so nothing
rewrites it.

## External tools — `reg tool` (optional module)

`.reg/tools` declares the CLIs a repository invokes and `docs/help/<tool>/<version>/` holds their
`--help`, captured verbatim, so a flag you write can be checked against a real capture. It is off
by construction until `.reg/tools` exists, and `tools: off` in `.reg/config` switches it off even
then. Before writing a flag for a declared tool: `reg tool show <name>`. Everything else —
declaring, capturing, and the advisory `flags` and `discover` passes — is in `TOOLS.md` beside
this file.

## Data shapes between stages

`reg` records no file formats and checks none. A contract keyed to a *filetype* was built here and
removed — see ADR-0150 for why the key was wrong and where structural enforcement belongs instead
(at the stage boundary, at runtime, versioned with the code: pandera for dataframes, pydantic for
structured records, plain asserts below that). What is still worth writing down needs no machinery:
when **two stages agree on the shape of the data passing between them**, record that agreement as an
`assumption` anchored to *both* scripts — the producer and the consumer — with `reopen_when` naming
what would falsify it. It enforces nothing; it is prose delivered at a good moment, since the hook
returns records on an `Edit` and whoever changes the consumer sees the producer's contract as they
change it.

## Curating the documents around the code

A registry does not stop documentation drifting; it changes where the drift lands and
gives you a test for it. **A durable fact that can name the code it governs is a
record. Only a fact with nothing to anchor to belongs in a document** — and `--affects`
being required is what makes that decidable rather than a matter of taste.

Two consequences worth knowing before you write any project document:

- **A guide that grows without shrinking is the failure this tool exists to fix.** If
  provisioning a registry leaves the 180 kB guide untouched, you have added a retrieval
  layer and kept the thing it was meant to relieve. Extracting a record means deleting
  the prose it came from.
- **A curation pass is the right moment to review each claim and run trusted checks
  with `reg verify`**.
  A `reopen_when` that has quietly become true marks a record whose premise expired,
  and nothing else in the toolchain will tell you.

**REQUIRED SUB-SKILL:** `reg-curate-docs` — the full pass, the routing table, the
harvest law, and the first-run migration for a repo with no `.reg/` yet.

## When not to use this

It pays off in a project that outlives your memory of it. For a two-week analysis script
it is overhead — say so rather than scaffolding a registry nobody will read.
