# Open-items pane and the `area` field: design

Date: 2026-12-26. Status: approved by the maintainer on 2026-12-26.

Decisions marked **(maintainer)** were made by the maintainer. Those marked **(call)** were made
while writing this and can be overturned.

## Why

The maintainer keeps asking agents "what other open items do we have left?" and knows little about
the answers. The registry holds them, but only shows them when queried. Two things are missing:

1. A place to see a repository's open records, filter them, and understand one without asking.
2. A way to see what sort of work they are. `kind` says how a fact is held (deferred, constant,
   assumption); it does not say whether the work is product, licensing or infrastructure. In a
   registry whose open records are all `deferred`, filtering by kind shows nothing.

## Goals

- One command in Claude Code opens a pane listing every open record of the current repository.
- Clickable buttons filter by record type and, once areas exist, by area.
- Expanding an item says enough to understand it without opening the file.
- A repository can give each record one area from a list it defines, and the pane shows how the open
  work is distributed over those areas.

## Non-goals

- **Several repositories at once (maintainer).** The pane shows the repository the session is in.
- **Items never recorded.** What an agent only mentioned in chat is not shown.
- **Changing records from the pane.** It reads; `reg set` stays the way to change a record.
- **Effort estimates.** The distribution counts records, and nothing suggests otherwise.
- **Deriving the area from `affects`.** See Approaches.
- **Labelling closed records, or labelling other repositories as part of these releases.**
- **An area filter in `reg mcp`, or an area column in `reg query --summary`** (call): add when missed.

## What would make this a failure

- An empty pane that means "could not read the registry" but reads as "nothing left to do".
- Areas that drift into near-duplicates, so the distribution stops meaning anything.
- A repository that never asked for areas seeing new warnings after an upgrade.
- Pressing a button in the pane destroying a half-written prompt.

## Approaches

### Where the pane lives

| Approach | Trade-off |
|---|---|
| **In the `reg-hover` mod: picked (maintainer)** | It already loads all records, refreshes when one changes, and is set up by `reg setup claude --mod`, so everyone who has it gets the pane with an upgrade. Cards and pane come as one package. |
| A separate mod | Independent on/off, but duplicates the loading code, and `reg setup` handles one mod today. |
| In the maintainer's private dashboard mod | Quickest, but reaches nobody else and is maintained outside this repository. |

### How a record gets its area

| Approach | Trade-off |
|---|---|
| **An `area` field checked against a per-repository list: picked (maintainer)** | Consistent names, one value per record, so counts add up. Agents must choose an area, and existing open records need one labelling pass. |
| Rules mapping paths to areas | No labelling, but wrong where it matters: a decision about a dependency's licence is anchored to the code that imports it. |
| Free-form tags | Flexible, but names drift, and several tags per record means the bars no longer add up to the total. |

## Release 1: the pane

A minor version bump, since there is something new to learn. Useful without areas.

### Opening it

- `/registry` opens it, titled "Registry: open items". Running it again reloads the records, which also
  picks up changes made outside the session. **(call)**
- It never opens by itself. **(maintainer)**
- Surfaces: terminal and desktop app, as the hover cards. Buttons are also reachable by keyboard.

### What it lists

Every record whose `reg query --json` object has `"open": true`: deferred work that is `open` or
`in-progress`; fallbacks, assumptions and constants that are `unreviewed` or `in-progress`; proposed
decisions. In-progress records first, then newest first. **(call)**

```
 [All 20] [Deferred 12] [Constant 5] [Assumption 2] [Decision 1]
 ────────────────────────────────────────────────────
 ▸ TODO-0019  Choose how long deleted notes are ke…
 ▾ TODO-0012  Export to PDF loses the footnotes of…
     Export to PDF loses the footnotes of long
     documents
     open · 29 days old
     <reason, if the record has one>
     <first paragraph of the body>
     Files: export/pdf.ts, export/notes.ts, app.ts +1
     [Ask Claude]
 ▸ CONS-0027  AUTOSAVE_SECONDS: how often a draft…
```

- **Type filter.** One button per kind with at least one open record, with its count, plus All. One
  is active at a time and is visibly marked. In the terminal the filter row stays in place while the
  list scrolls. The mod API offers that only there, so in the desktop app it scrolls with the list.
  **(call)**
- **A row** is a button: id in its kind's colour (as on the hover cards) and the title, cut to the
  pane's width. Pressing it expands the item; pressing again collapses it. One item is expanded at a
  time. **(call)**
- **An expanded item** shows the full title, disposition, age from `created`, `reason` if present,
  the body's first paragraph, and up to three `affects` entries with a count of the rest.
- **Ask Claude** adds this to the prompt box and does not send it **(maintainer)**:
  `Explain TODO-0012 ("<title>"): why it is open, what closing it would take, and whether it is
  worth doing now.` It is inserted beside any existing draft, never over it. If the box could not be
  filled, a toast says so. **(call)**

### When there is nothing to list, or not everything could be read

The pane lists whatever `reg` returns. A repository without `.reg/config` still has a working
registry, on the defaults, so a missing config file alone proves nothing. The first three cases below
must never look like the last:

| Case | The pane says |
|---|---|
| `reg` is missing, fails or times out | "Could not read the registry", with the first line of the error |
| Some record files cannot be read, or have no id or one already taken | A line above the list, "1 record could not be read; run reg lint". Never "Nothing open." |
| No records at all, and the root `reg` resolves to has no `.reg/config` | "No registry in this repository." |
| Records were read and none is open | "Nothing open." |

- **`reg query` has to change for the second case. (call)** Today a record with, say, merge-conflict
  markers in its header is dropped: `reg query --json` prints `[]`, exits 0 and says nothing. It will
  name each unreadable record on stderr. The exit code and the JSON stay as they are. Agents and
  people running `reg query` by hand gain the same notice.
- The root is the nearest `.reg/config` or `.git` going up, as `reg` and the mod's `findRoot` already
  resolve it. A repository nested inside one with a registry does not inherit it.
- The current loader swallows errors and stores an empty set; the pane needs the outcome kept.

### Constraints

- Usable with 250 open records, at the width of a docked side pane (about 46 columns), and above the
  prompt, where a terminal that is not fullscreen or is narrower than 110 columns puts it.
- A session never waits on `reg` to start; loading stays in the background.
- The hover cards behave exactly as before.
- Stored records gain fields (`open`, `created`, `affects`), so values an earlier version stored in
  the session must be handled.
- The mod keeps the name `reg-hover`: its link and settings entry carry that name (ADR-0516). Its
  own version and description change.

## Release 2: the `area` field

A minor version bump.

### In a record and in the configuration

```yaml
# .reg/config
areas:
  - product
  - engineering
  - infrastructure-security
  - licensing
  - privacy
```

```yaml
# a record's header
area: licensing
```

- One value per record, optional, valid for every kind. **(maintainer: one per record)**
- Names are lowercase letters, digits and hyphens. `none` is reserved. An unusable or repeated entry
  is refused with the key and value named, in line with ADR-0347. **(call)**
- `areas` is absent by default; `reg init` writes it only as a commented example. **(call)**
- An optional field, so `SCHEMA_VERSION` does not change (ADR-0314).

### Commands

| Command | Behaviour |
|---|---|
| `reg new --area NAME` | Writes the field. Refused if the name is not on the list, naming the allowed ones; refused if the repository has no list, naming the `areas` key. |
| `reg set ID --area NAME`, `--unset area` | The same checks. |
| `reg query --area NAME` | Filters; repeatable; combines with the other filters. `--area none` selects records without one, which is what a labelling pass works through. A name neither the list nor any record has is refused, as an unknown `--kind` is. |
| `reg query`, `reg show` | Show the area in full output. JSON already carries it. |
| Shell completion | Offers the repository's names, if that fits how completion is generated; otherwise nothing. |

The hook and the rendered rules files do not carry the area: it does not help someone editing the
file, and it would spend the hook's budget. **(call)**

### Lint, only where `areas` is set

- `unknown-area`, an **error**: a record's area is not on the list, whether the record is open or
  closed. Removing a name from the list therefore means relabelling the records that use it.
- `missing-area`, a **warning** **(maintainer: warns, does not block)**: an open record has no area.
  Closed records and untriaged imports are exempt.

Without the list, lint says nothing about areas, so an upgrade changes nothing for such a repository.

### In the pane

```
 [All 14] [Deferred 14]
 Area: All areas 14 ▾
         ┌ All areas 14 ───────────────┐
         │ Infrastructure security 5   │
         │ Product 4                   │
         │ Licensing 2                 │
         │ No area 3                   │
         └─────────────────────────────┘
```

- **A dropdown under the type buttons (maintainer, 2026-12-26).** It replaces the rows with bars this
  design first had: the counts stand in the options, most first, then "No area". It takes one line,
  so it stays in place with the type buttons wherever the pane is docked.
- The dropdown is absent while no open record has an area. **(call)**
- The two filters combine, and each one's counts reflect the other's selection, so no choice offered
  leads to an empty list. **(call)**
- An expanded item also shows its area.

### Telling agents

The `decision-registry` skill says: where `.reg/config` lists `areas`, give each new record the one
that fits best, chosen by what the work is, not by where the code lives. `SCHEMA.md` and
`docs/reference.md` document the key, field, flags and lint rules.

### This repository

It adopts the five names above **(call)** and labels its two open records in the same release.

## Records, tests, release steps

- Each release records its decision with `reg new`: the pane belonging to `reg-hover`, and the
  optional per-repository area. The alternatives above are the body.
- Release 1 extends `reg-hover.test.ts`: filtering, expanding, each case in the table above, a
  draft surviving Ask Claude, and the hover cards unchanged. A shell suite covers the new stderr notice. `claude plugin validate` and
  `claude plugin test` pass. The pane is then tried in a live session before release.
- Release 2 adds shell suites for the commands, both lint rules and the no-list case, plus pane tests
  for combined filters and counts.
- Both follow AGENTS.md "Releasing". Committed text names no private repository (ADR-0563).

## Left to the builder

File layout inside the mod, state keys, exact spacing and colours, how text is shortened, the order of
fields in the header, wording of messages beyond what is quoted here.
