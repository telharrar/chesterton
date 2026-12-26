# Open-Items Pane Implementation Plan (release 1 of 2)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `/registry` in Claude Code opens a pane listing every open record of the current repository, with clickable type filters, expandable items and an Ask Claude button.

**Architecture:** The pane is added to the existing `reg-hover` mod, which already loads all records and reloads them when one changes. The loader moves to its own file and starts keeping its outcome, so a failed read never looks like "nothing open". `reg query` gains a stderr notice for record files it cannot read, which the mod counts.

**Tech Stack:** Python 3 standard library (`reg.py`), Bash suites (`tests/`), TypeScript/TSX on Claude Code's mod API, tested with `claude plugin test`.

**Spec:** `docs/superpowers/specs/2026-12-26-open-items-pane-and-area-design.md`. This plan covers "Release 1: the pane" only. The `area` field gets its own plan after this ships.

## Global Constraints

- **No commit per task.** Every commit on `main` is a release (ADR-0489), and there are no feature branches. All tasks and both `docs/superpowers/` files go into the one commit of Task 5.
- Version `0.29.0`. The mod keeps the name `reg-hover` (ADR-0516); its own version becomes `0.2.0`.
- Read the records governing a file before editing it: `reg query --file <path>`.
- Committed text names no private repository (ADR-0563).
- The two existing drawing tests in `reg-hover.test.ts` pass without being edited.
- The pane never opens by itself, and a session never waits on `reg` to start.
- Surfaces: `terminal` and `desktop`. Usable with 250 open records at 46 columns.
- Never delete or overwrite with `rm`, `git reset`, `git checkout` or `sed -i`; they are blocked here.

**Engine rules, found by testing a throwaway copy:**

- `read($, x)` and `update($, x, …)` only accept an atom that is a `const` **of the same file**. Atoms cannot be imported, so each file declares the ones it uses, with the same key, initial value and shape.
- `types/index.d.ts` may contain no `import`. `Shaped<T>` resolves inside its `declare module 'claude-code'` block.
- `on('session.start', …)` may be registered once per mod. Start loading first, then register the command.
- `on` can be passed to a function in another file, and `loadRecords($)` can be imported.

**Commands used throughout:**

- Mod tests: `claude plugin test integrations/claude/reg-hover`
- Mod check, which also type-checks: `claude plugin validate integrations/claude/reg-hover`. Allowed output: the warnings about author and icon, and the existing `exitCode` type warning in `reg-hover.test.ts`. No others.

## Review Focus

1. The last item of the filtered type is closed while the pane is open: the filter falls back to All, not to an empty list. (Task 4)
2. A reload fails after a good one: the pane says it could not read the registry and shows no stale items. (Task 4)
3. A half-typed prompt is in the box: Ask Claude keeps it and separates its question by a blank line. (Task 4)
4. A record with a missing or malformed `created`: it sorts last and shows no age, never "NaN days old". (Task 3)
5. A record file vanishes between loading and expanding: the item still expands, without a body paragraph. (Task 4)

## Files

| File | Responsibility |
|---|---|
| `reg.py` | `cmd_query` names unreadable record files on stderr |
| `tests/test_reg_query.sh` | Tests for that |
| `integrations/claude/reg-hover/types/index.d.ts` | Contract: records, load outcome, pane state |
| `…/hooks/cards.ts` | Existing pure helpers; parses the added fields and the stderr count |
| `…/hooks/records.ts` (new) | Loader moved out of `register.tsx`: `loadRecords`, `findRoot`, `bodyOf`, `summaryOf` |
| `…/hooks/items.ts` (new) | Pure logic of the pane: which items, order, counts, texts |
| `…/hooks/pane.tsx` (new) | `/registry` and the drawing |
| `…/hooks/register.tsx` | Hover cards and event hooks; calls `registerPane(on)` |
| `…/hooks/items.test.ts`, `…/hooks/pane.test.ts` (new) | Tests for the two above |

---

### Task 1: `reg query` names record files it cannot read

**Files:**
- Modify: `reg.py` (`cmd_query`, directly after the `--json`/`--compact`/`--ids` usage check)
- Test: `tests/test_reg_query.sh` (new section before `test_summary`)

**Interfaces:**
- Produces, on stderr, exit code and stdout unchanged:

```
reg query: 1 record file(s) could not be read and are left out; run reg lint:
  docs/registry/TODO-0099-broken.md: <the parser's message>
```

- [ ] **Step 1: Write the failing tests**

```bash
printf '\n=== a record file that cannot be read is named, not dropped in silence ===\n'
expect_eq "a readable registry says nothing on stderr" "" "$(reg query --json 2>&1 >/dev/null)"
BROKEN="$R/docs/registry/TODO-0099-broken.md"
printf -- '---\nid: TODO-0099\n<<<<<<< HEAD\nkind: deferred\n---\nbody\n' > "$BROKEN"
WHOLE="$(reg query --json 2>/dev/null)"; RC=$?
expect_eq "the exit code stays 0" "0" "$RC"
expect_pass "stdout is still JSON" python3 -c 'import json,sys; json.loads(sys.argv[1])' "$WHOLE"
for mode in --json --ids --summary --open --quiet; do
    ERR="$(reg query "$mode" 2>&1 >/dev/null)"
    expect_pass "$mode counts it and names the file" bash -c \
        '[[ "$1" == "reg query: 1 record file(s) could not be read and are left out; run reg lint:"*"docs/registry/TODO-0099-broken.md: "* ]]' _ "$ERR"
done
mv "$BROKEN" "$SANDBOX_ROOT/"
```

- [ ] **Step 2: Run** `bash tests/test_reg_query.sh`. Expected: the five "counts it and names the file" checks FAIL, the rest pass.
- [ ] **Step 3: Implement** `_note_unreadable(st) -> None` in `reg.py` and call it from `cmd_query`. It prints the text above from `st.errors` (`.path`, `.message`), and nothing when the list is empty.
- [ ] **Step 4: Run** `bash tests/test_reg_query.sh`, then `bash tests/test_reg_mcp.sh`. Expected: `0 failed` in both; the MCP server passes stderr lines on as `notes`.
- [ ] **Step 5: Document it** in the `reg query` part of "Command tour" in `docs/reference.md`, one sentence.

### Task 2: The loader keeps its outcome and the fields the pane needs

**Files:**
- Create: `integrations/claude/reg-hover/hooks/records.ts`
- Modify: `types/index.d.ts`, `hooks/cards.ts`, `hooks/register.tsx`
- Test: `hooks/reg-hover.test.ts` (new cases only)

**Interfaces:**
- Consumes: the stderr line of Task 1.
- Produces:

```ts
// types/index.d.ts
export type RegRecord = {
  id: string; kind: string; title: string; disposition: string; reason: string; path: string
  open: boolean; created: string; affects: string[]
}
export type RegLoad =
  | { state: 'loading' }
  | { state: 'failed'; error: string }
  | { state: 'ready'; unreadable: number; hasConfig: boolean }
// PluginState['reg-hover']:
//   root: string | null
//   records: Shaped<Record<string, RegRecord>>   shape 'records-2', initial {}
//   load: Shaped<RegLoad>                        shape 'load-1', initial { state: 'loading' }

// hooks/cards.ts
export function unreadableCount(stderr: string): number   // the N of Task 1's line, else 0
export function firstLine(text: string): string           // first non-blank line, trimmed, or ''

// hooks/records.ts
export async function loadRecords($: EngineInterface): Promise<void>
export async function bodyOf($: EngineInterface, base: string, id: string, path: string): Promise<string>
export async function summaryOf($: EngineInterface, base: string, id: string, path: string, reason: string): Promise<string>
```

- [ ] **Step 1: Write the failing tests** in `describe('cards')`:
  - `parseRecords` on a record with `open: true, created: '2026-12-01', affects: ['a.ts', 'b.ts']` returns those values; on one without them returns `false`, `''`, `[]`.
  - `unreadableCount('reg query: 3 record file(s) could not be read and are left out; run reg lint:\n  a: b\n')` is `3`; `unreadableCount('')` and `unreadableCount('reg query: showing 2 of 9 (--limit)')` are `0`.
  - `mayWriteRecords('reg retire TODO-0001')` is `true` (the verb is missing today).
- [ ] **Step 2: Run the mod tests.** Expected: the new cases FAIL.
- [ ] **Step 3: Extend** `types/index.d.ts` and `cards.ts` as above.
- [ ] **Step 4: Move the loader** (`bodies`, `loads`, `findRoot`, `loadRecords`, `summaryOf`) from `register.tsx` to `records.ts`. Behaviour that changes:
  - `findRoot` returns `{ dir: string; hasConfig: boolean }`; the walk stays the same.
  - `bodyOf` is the cached file read that `summaryOf` does today; `summaryOf` returns `reason` or else `bodyOf`.
  - `loadRecords` writes `load` together with `records` and `root`, only from the newest load. Outcomes:

| What happened | `load` | `records`, `root` |
|---|---|---|
| Exit 0, JSON parsed | `ready`, `unreadable` from stderr, `hasConfig` from `findRoot` | the records, `dir` |
| Non-zero exit | `failed`, `firstLine(stderr)` or `reg exited <code>` | `{}`, `null` |
| Exit 0, stdout is not JSON | `failed`, `reg query printed no JSON` | `{}`, `null` |
| `$.process.run` rejects (no `reg`, timeout) | `failed`, `firstLine` of the error's message | `{}`, `null` |

  - `load` is not set back to `loading` on a reload, so an open pane does not flicker.
- [ ] **Step 5: Run the mod tests and the mod check.** Expected: `0 fail`; no new warnings.

### Task 3: The pane's logic, without drawing

**Files:**
- Create: `hooks/items.ts`
- Test: `hooks/items.test.ts`

**Interfaces:**
- Consumes: `RegRecord`, `RegLoad` from `../types`.
- Produces:

```ts
export function openItems(records: Record<string, RegRecord>): RegRecord[]
export function kindCounts(items: RegRecord[]): Array<{ kind: string; count: number }>
export function activeKind(wanted: string | null, items: RegRecord[]): string | null
export function kindLabel(kind: string): string            // 'deferred' -> 'Deferred'
export function ageText(created: string, nowMs: number): string
export function filesText(affects: string[]): string
export function askPrompt(r: RegRecord): string
export function unreadableLine(load: RegLoad): string | null
export function emptyMessage(load: RegLoad, total: number, open: number): string | null
```

- [ ] **Step 1: Write the failing tests**, one per line, with these values:
  - `openItems`: keeps only `open: true`; `in-progress` first, then `created` newest first, then higher number first; a record whose `created` is `''` or `'soon'` comes last within its group.
  - `kindCounts`: most first, ties alphabetical, kinds without items absent.
  - `activeKind('constant', items)` is `'constant'` while an item has that kind and `null` otherwise; `activeKind(null, items)` is `null`.
  - `ageText` with now = `Date.UTC(2026, 11, 26, 12)`: `'2026-12-26'` → `'today'`, `'2026-12-25'` → `'1 day old'`, `'2026-11-27'` → `'29 days old'`, `'2026-12-30'` → `'today'`, `''` and `'soon'` → `''`.
  - `filesText`: `['a']` → `'a'`; `['a','b','c','d','e']` → `'a, b, c +2'`; `[]` → `''`.
  - `askPrompt` for TODO-0012 titled `Export loses footnotes` is exactly: `Explain TODO-0012 ("Export loses footnotes"): why it is open, what closing it would take, and whether it is worth doing now.`
  - `unreadableLine`: `ready` with 0 → `null`; 1 → `'1 record could not be read; run reg lint'`; 2 → `'2 records could not be read; run reg lint'`; `loading` and `failed` → `null`.
  - `emptyMessage`:

| `load` | total | open | Result |
|---|---|---|---|
| `loading` | 0 | 0 | `'Loading…'` |
| `failed`, error `boom` | 0 | 0 | `'Could not read the registry: boom'` |
| `ready`, unreadable 0, `hasConfig: false` | 0 | 0 | `'No registry in this repository.'` |
| `ready`, unreadable 0, `hasConfig: true` | 0 | 0 | `'Nothing open.'` |
| `ready`, unreadable 0, `hasConfig: false` | 5 | 0 | `'Nothing open.'` |
| `ready`, unreadable 1, either `hasConfig` | 0 and 5 | 0 | `null` (the unreadable line stands alone) |
| `ready`, any | 5 | 2 | `null` |

- [ ] **Step 2: Run the mod tests.** Expected: FAIL, `items` does not exist.
- [ ] **Step 3: Implement** `items.ts` as pure functions.
- [ ] **Step 4: Run the mod tests.** Expected: `0 fail`.

### Task 4: The pane

**Files:**
- Create: `hooks/pane.tsx`
- Modify: `hooks/register.tsx` (call `registerPane(on)`; register the command in the existing `session.start` hook, after `void loadRecords($)`), `types/index.d.ts`
- Test: `hooks/pane.test.ts`

**Interfaces:**
- Consumes: everything Tasks 2 and 3 produce, `wrap` and `kindColor` from `cards.ts`.
- Produces:

```ts
export const PANE = 'registry'
export function registerPane(on: On): void
// PluginState['reg-hover'] gains: kindFilter: string | null; expanded: string | null
```

- Command: name `registry`, description `List this repository's open registry records in a pane`.
- Button keys, which the tests press: `all`, `kind-<kind>`, `item-<ID>`, `ask-<ID>`.

Drawing, top to bottom:

1. A wrapping row of filter Buttons: `All <n>`, then `<Label> <n>` per `kindCounts`. The active one has `variant="primary"`, the others `"secondary"`. Absent when nothing is open.
2. `unreadableLine`, in yellow, when not null.
3. One `Box` with `overflowY="scroll"` holding either `emptyMessage` or the items. That prop keeps 1 and 2 in place in the terminal; the desktop app ignores it.

An item is a plain Button reading `▸ <ID>  <title>` (`▾` when expanded), the ID in `kindColor`, the title cut with `wrap(title, room, 1)` so the row fits `e.props.bodyColumns`. Expanded, it is followed by an indented block, leaving out empty parts: full title in bold; `<disposition> · <ageText>`; `reason`; `bodyOf` paragraph; `Files: <filesText>`; the `Ask Claude` Button.

- [ ] **Step 1: Write the failing tests.** Mock as the existing drawing test does: session in `/repo/reglib`, `.git` and `.reg/config` in `/repo`, `process.run` answering JSON, `mock.clock(on)`, plus `command.register`, `ui.open`, `ui.toast`, `prompt.read` and `prompt.fill`. Fixture: `TODO-0012` (deferred, open, with a reason), `TODO-0019` (deferred, in-progress), `CONS-0027` (constant, unreviewed), `ADR-0001` (accepted, `open: false`). Run the drawing cases over `['terminal', 'desktop'] as const` with `bodyColumns: 46`.
  - **lists open records only:** item keys in order `item-TODO-0019` first; no `item-ADR-0001`; filter labels `All 3`, `Deferred 2`, `Constant 1`.
  - **filters:** pressing `kind-constant` leaves only `item-CONS-0027`; pressing `all` brings back three.
  - **expands one at a time:** pressing `item-TODO-0012` shows its reason, its body paragraph (read from `/repo/docs/…`, not `/repo/reglib/…`) and `ask-TODO-0012`; pressing `item-CONS-0027` removes `ask-TODO-0012`; pressing it again removes `ask-CONS-0027`.
  - **a vanished file still expands:** `fs.read` rejects; `ask-CONS-0027` is there.
  - **Ask Claude keeps the draft:** with `prompt.read` answering `fix the`, `prompt.fill` receives mode `append` and text `'\n\n' + askPrompt(r)`; with an empty box, `askPrompt(r)` alone. No `prompt.submit` is raised.
  - **a refused fill is said:** `isFilled: false` → toast `Could not add the question to the prompt box.`
  - **the filter falls back:** filter `constant`, then a reload in which `CONS-0027` is closed: both deferred items are listed.
  - **a failing reload is not "nothing open":** a reload exiting 2 with stderr `reg: error: boom` shows `Could not read the registry: reg: error: boom` and no item.
  - **an unreadable record is not "nothing open":** JSON `[]` with Task 1's stderr line shows `1 record could not be read; run reg lint` and no `Nothing open.`
  - **no registry, nothing open:** the two messages of Task 3's table.
  - **the command reloads:** running `/registry` runs `reg query --json` again, opens pane `registry` titled `Registry: open items`, and answers `Open items pane opened.`; with `isPlaced: false`, `Could not show the pane: <reason>`.
  - **250 records:** all 250 item Buttons are drawn and no row's text is longer than 46.
- [ ] **Step 2: Run the mod tests.** Expected: the new file FAILS.
- [ ] **Step 3: Implement** `pane.tsx` and wire it in `register.tsx`. The command starts `loadRecords($)` without waiting for it, then opens the pane with `columns: 56`.
- [ ] **Step 4: Run the mod tests and the mod check.** Expected: `0 fail`, the two older drawing tests unedited, no new warnings.

### Task 5: Record, document, try, release

**Files:**
- Modify: `integrations/claude/reg-hover/.claude-plugin/plugin.json`, `docs/reference.md` ("The hover cards (`--mod`)"), `CHANGELOG.md`, `README.md`, `.pre-commit-hooks.yaml`, `.claude-plugin/plugin.json`, `reg.py` (`__version__`), `uv.lock` only if the version is in it
- Create: one record under `docs/adr/`; rendered files from `reg render`

- [ ] **Step 1: Record the decision** with `python3 reg.py new --kind decision --disposition accepted`, title `The open-items pane is part of the reg-hover mod, and says why when it lists nothing`. Affects: `integrations/claude/reg-hover/**`. Reason: the mod already loads and refreshes every record and is set up by `reg setup claude --mod`. Reopen when: someone needs the pane without the hover cards, or an empty pane is found over records that were not read. Body: the three approaches from the spec, in a few lines.
- [ ] **Step 2: Run** `python3 reg.py render`, then `python3 reg.py lint`. Expected: `no findings`.
- [ ] **Step 3: Update the mod's manifest:** version `0.2.0`, description `Hover cards for registry IDs in Claude's replies, and a pane listing the open records (/registry)`.
- [ ] **Step 4: Document** the pane in `docs/reference.md` beside the hover cards: the command, the filters, Ask Claude not sending, and that it needs `--mod`.
- [ ] **Step 5: Bump to 0.29.0** following AGENTS.md "Releasing", steps 1 to 3. CHANGELOG: Added, the pane; Changed, the `reg query` notice.
- [ ] **Step 6: Run everything.** `bash tests/run_suites.sh` and the mod tests. Expected: no failures. Report any failure with its output.
- [ ] **Step 7: The maintainer tries it.** Ask them to run this in a registry with open records, and wait for their answer:

```bash
claude --plugin-dir <this checkout>/integrations/claude/reg-hover
```

  Check together: `/registry` in the fullscreen terminal and in an ordinary one, clicking a filter, expanding an item, Ask Claude with a half-typed prompt. Try the desktop app too, where the blank line before the question is unverified. The checkout's mod wins over an installed one of the same name; the mod runs the `reg` on PATH, so put this checkout's first to see the unreadable-record line.
- [ ] **Step 8: Commit** everything, including both `docs/superpowers/` files, as one commit: `feat(mod): list the open records in a pane, and name unreadable ones in reg query; Chesterton 0.29.0`.
- [ ] **Step 9: Ask before publishing.** Tagging, pushing and the GitHub release put 0.29.0 on PyPI, which cannot be undone. Ask the maintainer for that explicitly, then follow AGENTS.md "Releasing", steps 4 and 5.
