# File contracts

**Each permanent file answers exactly one question. Content that answers a different
question belongs in the file — or the record — that owns that question.**

The registry changed this list. Four documents that a pre-registry repo needs
(`BACKLOG.md`, `ASSUMPTIONS-AND-FALLBACKS.md`, `DECISIONS.md`, `TODO.md`) are replaced
by record kinds, because every fact they held names code and can therefore be
anchored. What remains is the set below.

| File | The one question it answers | Voice |
|---|---|---|
| **AGENTS.md / CLAUDE.md** | What must an agent *do* or *not do* here? | Imperative, present |
| **PROJECT-LOG.md** | What is true *now*, and which decisions got us here? | Terse, dated, referential |
| **CONTEXT.md** | What does this *term* mean in this project? | Definitional |
| **README.md** | How does a *user* install and use this? | Instructional |
| `docs/registry/`, `docs/adr/` | Why is *this code* like this? | One fact, anchored |
| `docs/specs/*` | *Why* is it built this way? | Argumentative |
| `docs/plans/*` | What are the *steps*? | Checklist |

---

## AGENTS.md / CLAUDE.md

**Rules an agent must follow.** Imperative and present-tense.

Belongs here: invariants, prohibitions, "use X not Y", the recipe for adding a
component, the commands to run, what each module is for.

Does **not** belong here:

- **Dated narrative** → PROJECT-LOG.md. A rules file with many `2026-…` passages is
  doing the log's job. Grep for it; the count is usually a surprise.
- **"We assume…" / "falls back to…"** → an `ASMP` or `FLBK` record. These read as
  rules and are not: a rule is what you must do, an assumption is what might be false.
- **"We should eventually…"** → a `TODO` record, or the backlog exception.
- **A measured result** → PROJECT-LOG.md. "Repaired 2 750 rows" is history; "never
  infer which column is right — consult the source" is the rule it produced. Keep the
  second, move the first.

The compression test: **can this sentence be obeyed?** If not, it is not a rule.

> Keeping the *rule* while moving the *incident* is the single highest-value move in a
> curation pass. A rules file typically carries one sentence of rule per paragraph of
> archaeology, and the archaeology is what makes it unreadable.

---

## PROJECT-LOG.md

**What is true now, and the decisions that got us here.** Not an audit log — git is
the audit log, and git is immutable, complete, and already holds every entry you are
considering compacting.

Structure that works:

```markdown
# Project log

## Current state (YYYY-MM-DD)
| | |
|---|---|
| <the handful of numbers someone needs today> | |

## YYYY-MM-DD — <what changed, as a title>
<what moved, what it cost, what was measured>

## Foundations (settled; one line each)
- **YYYY-MM-DD** — <one line>
```

**Compact the narrative, keep the constraint** — and under a registry, a surviving
constraint usually becomes a *record*, not a log entry, because it names code.

**What compacts and what does not:**

- **Steps taken** compact away. "Added the `Account` dataclass", "12 tests pass" —
  scaffolding for something that is now a stable foundation. One line, or none.
- **Superseded states** collapse to the current one. If an index went flat-dict →
  bisect → B-tree, only the B-tree is live.
- **Constraints discovered stay** — but usually *as a record*, not as a log entry.
  "ROUND_HALF_EVEN breaks the German tax tests" is an `ASMP` anchored at the tax
  module, where it reaches the next editor. If a constraint is the only survivor of an
  entry, write the record and let the entry go.

The foundation/frontier split: detail is proportional to churn. Settled foundations
get one line stating what exists; the actively-changing surface keeps its tradeoffs,
because those are still being revisited.

---

## CONTEXT.md

**A glossary, and nothing else.** What a domain term means in this project, especially
where it differs from the term's ordinary meaning.

This file is where you put the fact that a word is overloaded — "a *session* means
one signed-in user here, not one HTTP connection as the web framework's docs use it". That is not a rule, not an assumption about code, and not history.

Resist growing it into a design document. One entry, one term, one paragraph. If an
entry starts explaining *why the code handles the term that way*, that half is a
record.

---

## README.md

**How a user installs and uses this.** The front door.

Not an index of internal documentation. A list of every doc in the repo is scope creep
into the one file aimed at someone who does not work here yet — and under a registry
the index already exists: `reg query`.

A short "where things live" section naming the permanent files is fine. An entry per
record is not.

---

## docs/registry/ and docs/adr/ — the record contract

**One fact, one file, anchored to the code it governs.** Full field reference is in
`decision-registry`'s SCHEMA.md; what matters for curation:

- **`--affects` is required.** That is the test that decides record-vs-document.
- **`disposition` is required and has no default.** A register with a disposition
  column drives elimination; one with only a severity column drives accumulation.
- **Keeping costs more than recording.** An eliminated record needs nothing but the
  title. A record you *keep* owes a `reason` and a `reopen_when`.
- **`reopen_when` is a predicate, not a date** — and you must **run it**. A falsifier
  that is true the day it is written is worse than none: it marks a live record as
  already needing review, and the next reader learns to ignore the column.
- **Numbers are never reused**, and the counter is repo-wide across both directories.
  Deleting a record breaks every `@reg <id>` marker pointing at it. Retire the
  disposition instead.

**Dispositions differ by kind, and `reg new` enforces it.** `fallback`, `assumption`,
`constant` and `decision` take `accepted` / `guarded` / `eliminated`; `deferred` takes
`open` / `in-progress` / `done` / `wontfix`. So `open` is a **resting state** for a
deferral and an **alarm** for a fallback — never read one distribution as the other,
and never report "N open records" without saying which kinds they are.

---

## docs/specs/ and docs/plans/ (working tier)

Deleted when the work is done **and** the durable content has reached a record or a
permanent file.

**A spec is the highest-risk file in a curation pass**, because it is where assumptions
hide in argumentative prose. "We can rely on the input being sorted" reads as reasoning
and is an `ASMP` about a specific reader. Harvest specs before plans; plans are mostly
steps and steps are rarely durable.

Verify shipped-ness against the code, never against a `Status:` banner.

**Do not keep a "rebuilt" or condensed spec.** Ask what one would contain after the
harvest: architecture (an architecture doc owns shape), decisions (`ADR`), assumptions
(`ASMP`), open items (`TODO`). Nothing is left over, so a rebuilt spec is one more copy
of facts that already have homes. The test after a harvest is **"is there a durable fact
with no home?"** — if there is, that is a missing *record*, never a missing spec.

### An `affects` anchor names CODE, never a working-tier document

This is the rule that makes the deletion above actually possible, and it is easy to
violate while feeling careful. A record anchored to a spec or plan has two failure modes
neither author intends:

1. **The hook fires on the wrong event.** The record is injected when somebody edits *the
   spec* — which nobody does after implementation — instead of when they touch the code it
   governs. It is invisible at exactly the moment it was written for.
2. **It silently promotes the document to permanent tier.** Deleting a file a record
   anchors to is a `dangling-glob` **error**, so a handful of `affects` lines quietly
   repeal the working-tier rule. Observed in the field: eleven records anchored into a
   `specs/` + `plans/` tree, one of them with a spec as its *only* anchor.

Re-anchoring is not mechanical. Where a record already names code, the working-tier glob
simply drops. Where it names none, finding one means restating what the record is actually
about — and if there is honestly no code to name, that is **a fact with nothing to anchor
to**, which belongs in a document rather than in a record with a fabricated anchor.

### Provenance is a COMMIT, not a path

A harvested record that says *"harvested from `docs/specs/…`"* creates a dangling pointer
the moment that spec is deleted — often in the same pass that wrote it. Git is the
immutable record, so **name the sha**. A one-row-per-deleted-file bridge (old path, last
commit, successor records) resolves the rest, and **every successor in it must be checked
to resolve**: a bridge pointing at a missing record is worse than no bridge.

### The one thing that does not move into a record

**A table a TEST parses is a specification, not commentary.** If a test validates an
artifact against a spec's table, those are two independent renderings that must agree —
inline the table into the test and it compares the artifact against itself. Move such a
table somewhere a test can still read it, and put it where its *content* is legal: a
rename specification has to name the old identifiers, so it belongs beside the migration
tooling that is already exempt from the guard forbidding them, not in a document the guard
enforces. **When a guard objects to a move, suspect the placement before the guard** —
widening an exemption to fit a file is how a guard becomes decoration.

---

## The backlog exception

A repo with a registry keeps a `BACKLOG.md` **only** for deferred work that cannot be
anchored, because the code does not exist yet:

- a design nobody has started, and the open questions that block it
- options surveyed and deliberately not taken, with no code either way
- an item whose meaning is lost and cannot be honestly filed

Contract: **every entry names its blocker**, and the file states its own boundary at
the top so the next agent does not grow it back into a general to-do list.

```markdown
# Backlog

Deferred work **with a code anchor is a `reg` record** (`kind: deferred`);
`reg query --open` is the view. This file holds only what cannot be anchored —
work whose code does not exist yet. **When such work acquires a file, it stops
belonging here and becomes a record.**

## <Item>
<What it is.>

**Blocked on** <the blocker — a decision, a dataset, a person, or "nothing:
nobody has picked it up", which is also honest.>
```

If it grows past a screen, it has started collecting things that should be records.
Re-apply the anchor test.

---

## Bootstrap templates

Only for files that are genuinely missing. **Never bootstrap a file the registry
replaces** — see the deletion table in SKILL.md.

```markdown
# Project log

What is true now, and the decisions that got us here. Terse and dated.

Git is the audit log; this file is not. Entries compact as they settle. A constraint
discovered the hard way does not compact away — it becomes a rule in AGENTS.md or a
record in docs/registry/, and the entry that carried it goes.

## Current state (YYYY-MM-DD)

## Foundations (settled; one line each)
```

```markdown
# Context

Domain terms as this project uses them, especially where that differs from ordinary
usage. Definitions only — reasoning about the code belongs in a record.

## <Term>
<Definition. Note explicitly if an upstream source uses the same word differently.>
```
