---
name: reg-curate-docs
description: Use when a repo's documentation has drifted - AGENTS.md/CLAUDE.md has grown into a catch-all, PROJECT-LOG.md reads as a per-commit diary, stale specs and plans have piled up, scratch files like NOTES.md, TODO.md or BACKLOG.md litter the root, or assumptions, fallbacks and deferred work have no fixed home. Also use when open records need sorting by area of work, or the `areas:` list itself needs review. Also use when onboarding a repository to `reg` for the first time, or migrating docs to the decision-registry conventions.
license: Apache-2.0
author: telharrar
compatibility: Requires the reg CLI on PATH (Chesterton, Python 3.10+), e.g. uv tool install git+https://github.com/telharrar/chesterton, and a shell to run it.
metadata:
  hermes:
    tags: [documentation, adr, decision-records, onboarding]
    category: software-development
    requires_toolsets: [terminal]
---

# Curating docs into the registry

**REQUIRED BACKGROUND:** You MUST understand `decision-registry` before using this
skill. It defines records, kinds, dispositions, anchors and `reopen_when`. This skill
is that doctrine applied to the documents that accumulate *around* the code.

## The core principle

Documentation rots in two directions at once: **files accumulate** that should have
been deleted, and **content accumulates in the wrong file**. Cleaning only the first
makes the second worse, because durable knowledge stranded in a deleted file dies
with it.

**The registry changes where "the right file" is.**

> **A durable fact that can name the code it governs is a RECORD, not a document.
> Only a fact with nothing to anchor to belongs in a document.**

That is the whole routing rule, and it is testable rather than a matter of taste:
`reg new` requires `--affects`, and `reg lint` has a `no-anchor` rule. If you can
honestly name a file, glob or symbol, it is a record. If you cannot, it is one of the
few documents below.

**Why this beats a document, concretely:** a record reaches you at the moment you
touch the code it governs, because the hook injects it on an Edit. *"Do not re-run
this scorer as it stands"* is inert in a file nobody opens and load-bearing in the
hook output when someone opens the scorer.

## The routing table

| The fact… | Home |
|---|---|
| names a file, glob, symbol — or an **absence** at a path | **a `reg` record** — pick the kind below |
| is dated narrative: what happened, what was measured, what moved | **PROJECT-LOG.md** |
| is a rule an agent must follow | **AGENTS.md / CLAUDE.md** |
| defines a term | **CONTEXT.md** (a glossary, and nothing else) |
| tells a *user* how to install or use the thing | **README.md** |
| is in-flight session state | **a handoff doc, outside the repo** |
| is deferred work with **no code at all** to anchor to | the one document exception — see below |

Kinds, from `decision-registry`:

| Ask | Kind |
|---|---|
| Does it silently turn "we don't know" into an answer? | `fallback` (`FLBK`) |
| Is it a belief the code relies on that could be false? | `assumption` (`ASMP`) |
| A choice among real alternatives, hard to reverse? | `decision` (`ADR`) |
| Known-incomplete work? | `deferred` (`TODO`) |
| A magic value that needs explaining? | `constant` (`CONS`) |

## Files this skill DELETES on sight

These are the pre-registry homes for facts the registry now owns. In a repo with a
registry they are **duplicate homes**, and a second home for one fact is exactly how
the two drift apart.

| File | Why it goes | Where its content belongs |
|---|---|---|
| `ASSUMPTIONS-AND-FALLBACKS.md` | `ASMP` and `FLBK` records own this, anchored | `reg new --kind assumption` / `--kind fallback` |
| `BACKLOG.md`, `TODO.md`, `NEXT.md`, `ROADMAP.md` | `kind: deferred` owns this; `reg query --open` is the view | `reg new --kind deferred` |
| `DECISIONS.md`, a hand-rolled ADR log | `kind: decision` owns this | `reg new --kind decision` |
| `NOTES.md`, `SCRATCH.md`, `HANDOFF.md` | never had permanent status | harvest, then delete |

**Do not "bootstrap" any of them.** Their absence in a registry repo is correct, not
a finding. If you catch yourself creating one because the repo lacks it, you are
about to build the second home this skill exists to remove.

> **The one exception, and keep it tiny.** Deferred work whose *code does not exist
> yet* cannot be anchored — `reg new` would reject it, and a plausible-looking anchor
> is a fabricated one. Options surveyed and never taken, a design nobody has started,
> a question only a human can answer. A `BACKLOG.md` holding **only** these is
> legitimate. When such work acquires a file, it stops belonging there and becomes a
> record. If the file grows past a screen, re-apply the anchor test — it has started
> collecting things that should be records.

## Tiers

| Tier | Files | Deletion rule |
|---|---|---|
| **Records** | `docs/registry/*`, `docs/adr/*` | Keep the investigation when closing a record. Use `reg supersede` for a replacement decision. Only `reg retire` can remove a settled record and reserve its number. |
| **Permanent** | AGENTS.md/CLAUDE.md, PROJECT-LOG.md, CONTEXT.md, README.md | Never deleted. Curated — content moves in and out, the file stays. |
| **Working** | `docs/specs/*`, `docs/plans/*` | Deleted when the work is done **and** its durable content has reached a record or a permanent file. |
| **Disposable** | root scratch notes, session handoffs, completed refactor plans | Deleted on sight — after harvesting. |

> **ADRs are records, not working-tier.** A pre-registry curation habit treats an ADR
> as a document to prune once the decision is old. Under `reg` an `ADR` is a numbered
> record on the same repo-wide counter as every other kind, and deleting one breaks
> every `@reg <id>` marker pointing at it. Check `reg refs ID` before retirement. Never remove a record by hand.

**A file's tier is decided by its role, never by its age.** A three-year-old `ASMP`
record is permanent; yesterday's `NOTES.md` is disposable.

## The Harvest Law

**Before any file is deleted, every durable fact in it must already exist in a record
or a permanent file.** Not "be summarized in the commit message" — exist, findable.

Durable = an **assumption**, a **fallback**, a **constraint discovered the hard way**,
a **decision rationale**, or **deferred work**. Every one of those is a `reg` kind,
which is the point: harvesting is now mostly *writing records*, not moving prose
between documents.

Not durable = task checklists, status banners, restatements of what the code plainly
says, attributions git already stores.

**The stranding trap.** The dangerous case is not the file you are deleting today —
it is the durable fact sitting in a *working-tier* file that looks safe because it is
still on disk. An assumption living only in an implemented design spec is already
lost; it just has not been deleted yet. Write the record **in the same pass**, even
if you are keeping the spec.

**Never invent an anchor to preserve something.** If a note says "ask Priya about the
FX thing" and nothing in the repo says what that means, do not file it against a
plausible-looking file. `--affects` is a claim about what governs that code, and a
wrong one is worse than a deletion because it looks authoritative. Report it as
unresolvable and drop it.

## Workflow

1. **Confirm the tree is committed.** `git status --porcelain` must be clean; anything
   you delete must be recoverable. **An untracked file is not recoverable — commit it
   before deleting it.** If the tree is not a git repo at all, say so explicitly and
   let the human decide rather than assuming recoverability.
2. **Preflight the registry.** If `.reg/` does not exist, this is a first run — see
   *First run* below. If it does, run `reg lint` and save the inventory
   from `reg query --json`. Follow step 7 once for a baseline. Keep the results for
   the final comparison.
3. **Inventory.** List every markdown file; assign each a tier. Triage with the greps
   below before opening anything. `reg doctor`'s `legacy-docs` line names the
   pre-registry documents and every ADR directory reg does not read yet.
4. **Verify what actually shipped** before touching `docs/plans/` or `docs/specs/`.
5. **Harvest into records first.** For each durable fact, apply the anchor test and
   run `reg new`. Do this *before* deleting anything, as a separate reviewable step.
6. **Route what is left** to a permanent file per the routing table.
7. **Review every reopening condition.** Read `reopen_when` as prose. Never pass it
   to a shell. Review claims against the code, tests and available evidence. Identify
   any that need a live session, private settings or other evidence you lack.

   Run `reg verify --print-only` to inspect the optional `check` commands. They run
   with your environment and permissions. In a trusted repository with
   `verify: enabled`, run `reg verify --all` after reviewing the commands. Leave
   verification disabled where the owner has not opted in. Report checks that
   were only printed. For stable, independent checks you can add `--reuse-identical`
   to share one result per exact command within that invocation.

   After harvesting, inspect changed commands again before running them. Use
   `reg verify --changed HEAD` for uncommitted edits or name the affected IDs.
   Include checks that depend on changed fixtures or scripts outside their anchors.
   Repeat the full run only when the changes could affect the whole registry.

   Count the outcomes against the inventory from `reg query --json`. A check exits
   0 for `REOPEN` and 1 for `HOLDS`. Investigate each `REOPEN` and distinguish a
   changed premise from a faulty check. Diagnose `UNEVALUABLE` separately. Review
   `NO-CHECK` records manually. A passing check may cover only part of the claim.

   For a positive control, use a disposable test registry with a known `true`
   check and confirm that its ID appears under `REOPEN`. Keep test records out
   of the project registry.
8. **Review the areas of work**, as described under *Areas of work* below.
9. **Delete husks** with `git rm`, so removal is staged and reviewable.
10. **Compact PROJECT-LOG.md**, then append one entry recording the curation pass.
11. **Check every cross-reference resolves.** Deleting files breaks links in the ones
    you kept, including from code and templates, not just other docs.
12. **`reg lint`** must pass, and **report**: what became a record, what moved where,
    what was deleted, what you dropped entirely, and the areas part described below.

### Areas of work

An area says what a record's work is about: product, licensing, privacy. The names are
the owner's, listed under `areas:` in `.reg/config`. You label records; you propose
changes to the list and leave making them to the owner.

**The repository lists areas.** Give every open record one, choosing by what the work
is, not by where the code lives:

```bash
reg query --open --area none                 # still to label
reg set TODO-0042 --area licensing
reg query --area <name>                      # what a name covers, closed records included
```

Relabel each record `reg lint` reports as `unknown-area`. Then read the list against
the records. The report's areas part holds:

- the open records per area, as counts
- each label you chose that could reasonably have been another
- proposed changes to the list: a name no record uses, two names covering the same
  work, work that fits no name. "None" when there are none.

**It lists none, and `reg query --open` returns ten records or more.** Label nothing.
The report's areas part is a proposed list: three to six names drawn from what the open
records are about, the number of open records each would get, and the `areas:` block to
paste.

**It lists none, and fewer than ten are open.** Leave areas out of the report.

**Renaming or merging an area, once the owner agrees:** add the new name to the list,
`reg set` every record `reg query --area <old>` returns, then take the old name off. In
that order `reg lint` passes at every step.

### Triage greps

```bash
grep -nE '\b20[0-9]{2}-[0-9]{2}-[0-9]{2}\b' AGENTS.md            # narrative in a rules file
grep -niE 'we assume|assumes|falls? back|fallback|defaults? to' AGENTS.md docs/ -r
grep -niE 'eventually|deferred|not yet|blocked on|would need|out of scope|TODO' AGENTS.md
```

A rules file with many dated passages is a rules file doing the log's job. A rules
file full of "we assume" and "falls back to" is a rules file doing the registry's job.

### Voice tells you the destination

| If a passage reads like… | It belongs in |
|---|---|
| "We assume…", "falls back to…", "if X is unavailable we…" | a record — `ASMP` / `FLBK` |
| "We should eventually…", "blocked on…", "nobody has had time" | a record — `TODO` |
| "We chose X over Y because…" | a record — `ADR` |
| "This is set to 4096 because…" | a record — `CONS` |
| "On 2026-03-02 we found… then we fixed…" | PROJECT-LOG.md |
| "Always…", "never…", "use X, not Y" | AGENTS.md |
| "Run `pip install`…" | README.md |

Note the top four all land in the registry. In a pre-registry repo they landed in
four different documents, which is why those documents exist and why they now don't.

### Never trust status banners or checkboxes

A plan's `Status:` line and its `- [ ]` boxes record what someone *intended*, updated
by hand if at all. In one real repo, 20 plans that had all shipped carried **771
unchecked boxes and zero checked ones**. An agent trusting checkboxes would have
concluded nothing was done.

Verify against reality: read the plan's stated deliverables — file paths, function
names, commands — and check whether they exist.

```bash
git log --oneline --all -- <path/the/plan/said/it/would/create>
ls <path/the/plan/said/it/would/create>
```

### Deleting files

Use `git rm`. If deletion is blocked by a permission prompt or sandbox rule, **stop
and hand the list to the human.** Do not route around a deletion guard with
`python -c os.remove`, `mv`, `find -delete`, or any other spelling — a blocked
destructive action is a decision, not an obstacle. Finish the harvest, then report
which files are pending and why each is safe.

**Hand that list to the human, not to another agent.** If you are a subagent, do not
close by passing a blocked `rm` up to your caller to run.

## First run: migrating a repo that has no registry

Same pass, with a preflight. The volume is the only real difference — a repo that has
never had a registry may hold hundreds of routable facts.

```bash
reg init                      # .reg/config + record dirs
reg scan                      # advisory: fallback-shaped code. Exits 0, always
reg tool discover <paths>     # commands nobody declared
```

Three rules specific to a first run:

- **`reg scan` is your harvest work list, not a gate.** It reports fallback-shaped
  sites; each one is a candidate record with the anchor already identified. Its
  false-positive rate is irreducible by design. Never ask for it to be tightened.
- **Do not write a record per scan finding without reading the site.** Whether a
  `2>/dev/null` hides a real failure or correctly silences a probe is *intent*, and
  intent is not in the text.
- **`reg tool discover` cannot see a command invoked through a variable.** A script
  that builds `$PG_CTL` from a directory variable invokes a tool `discover` will never
  propose. Declaring is voluntary and a miss leaves a gap rather than a wrong answer —
  but the gap is invisible, so check for indirect invocations by hand.

Migrating an existing hand-written `BACKLOG.md` or `ASSUMPTIONS-AND-FALLBACKS.md` is
the same anchor test applied entry by entry. Expect most entries to become records
and the file to end up deleted or nearly empty; that is the pass working.

## Compacting PROJECT-LOG.md

**Compact the narrative, keep the constraint** — and under a registry a surviving
constraint usually becomes a *record*, not a log entry, because it names code. Test
each entry: **"must a reader know this to work on the project today?"** If no, and it
records no constraint, compact it.

Full contract, including the foundation/frontier split and what never compacts away:
[file-contracts.md](./file-contracts.md).

## Rationalization table

| Excuse | Reality |
|--------|---------|
| "The repo has no BACKLOG.md, so I should create one" | Its absence is **correct** in a registry repo. `kind: deferred` owns deferred work and `reg query --open` is the view. |
| "This deferral is about the whole project, so it has no anchor" | Almost every deferral names *something* — the module that would change, the script that would run, the config that caps it. Try to name a file before concluding you cannot. |
| "The registry is for code; docs are separate" | The registry is for **facts about code**, wherever they are currently written down. A prose paragraph about a fallback is a record in the wrong place. |
| "ASSUMPTIONS-AND-FALLBACKS.md is a well-known convention" | It is the pre-registry convention. Keeping both means one fact in two files, which is what drift is. |
| "It's easier to read them all in one file" | `reg query` lists every record; `reg query --open` filters. You gained a query and lost a stale document. |
| "I'll note the durable content in the commit message" | Nobody greps commit messages for assumptions. Record or permanent file, or it doesn't exist. |
| "The assumption is documented — it's right there in the spec" | In a spec that is implemented and therefore due for deletion. Stranded, not documented. |
| "The plan says Status: COMPLETE, safe to delete" | Verify against the code first. Banners are hand-maintained and lie in both directions. |
| "This ADR is old, prune it" | ADRs are records. Supersede it, or `reg retire` it once its successor carries the lesson; never `rm` the file. |
| "PROJECT-LOG is append-only; editing it falsifies history" | Git is the immutable record. The log is a living current-state document — that is its stated job. |
| "I'll add a doc index to README so everything's discoverable" | README answers a *user's* question. `reg query` is the index. |

## Red flags — STOP

- About to **create** BACKLOG.md, ASSUMPTIONS-AND-FALLBACKS.md, DECISIONS.md or
  TODO.md in a repo that has `.reg/`
- About to `git rm` a spec or plan you have not read for assumptions
- About to leave an assumption in a file you just marked "safe to delete"
- Writing `--affects` you are not sure is true, to get a record to save
- Reaching for a non-`rm` spelling after a deletion was blocked
- About to delete an ADR because the decision is old
- Finished the pass without running `reg lint` and reviewing reopening conditions and checks
- Finished with a BACKLOG.md longer than a screen — re-apply the anchor test
- A dated, past-tense, or aspirational section on its way into AGENTS.md

## Common mistakes

**Applying the anchor test to one file and not the next.** The known failure mode,
observed in the field: an agent correctly refused to create
`ASSUMPTIONS-AND-FALLBACKS.md` because `FLBK`/`ASMP` already owned that question, then
created `BACKLOG.md` in the same pass — because `kind: deferred` renders as `TODO-*`
and *the names do not look alike*. Match on the **function**, never on the name. Ask
"which `reg` kind would hold this?" for every document you are about to create.

**Tidying in place instead of routing.** Rewriting a rules file's assumption section
into cleaner prose leaves it in the wrong file. Route it.

**Growing the log while "cleaning" it.** Backfilling missing entries is correct; doing
only that is not curation.

**Writing one record per document section.** A section usually holds several facts.
One record, one fact — `reg lint` warns when a body names a file the record does not
cover.

**Treating a partial checkout as staleness.** If docs reference files that don't
exist, suspect an incomplete tree before concluding the docs are fiction. Ask.

**Curating user-owned files.** A file that declares itself user-owned is out of scope.
Read it for context, propose changes, edit nothing.

## When not to use this

A repo that will not outlive your memory of it does not need a registry, and does not
need this pass either. Say so rather than scaffolding a structure nobody will read.
