---
id: ADR-0269
kind: decision
title: "Imported records keep their numbers and carry imported: until a human triages them"
disposition: accepted
reason: "A repository adopting reg already has docs/adr/. Renaming or renumbering what it has, or inventing a falsifier nobody wrote, would make day one of adoption a loss. So numbers are kept where free, files are renamed in place, and imported: folds the two missing facts into one warning until it is removed."
reopen_when: "A fourth ADR format shows up in the wild that auto-detection misreads (try `reg import <dir> --dry-run` on it), or imported: records outnumber triaged ones a month after an import."
affects:
  - reglib/importer.py
  - reglib/lint.py
created: 2026-09-12
updated: 2026-11-22
---

**Why a field, not a disposition.** `rejected` and `deprecated` have no reg disposition, and adding
one for import alone is a schema change for one caller. The record stays `proposed` and keeps the
original in `legacy_status`.

**Why `affects` is omitted.** The frontmatter subset has no empty-list spelling, so `imported:`
also softens the missing field. The hook never delivers an unanchored record, so an untriaged
import costs no context.

**Why the import grandfathers its own over-budget fields.** An imported `reason` is someone else's
prose, and the `field_budget` ratchet (ADR-0276) blocks any over-budget field not in
`.reg/budget-baseline`; without grandfathering, the adoption commit would be refused by its own
hook. So every over-budget field the run creates joins the baseline, and the count is printed.
The baseline is written before any source is unlinked: records written, sources gone and baseline
missing is the one state a re-run cannot repair.

**Why a duplicated old number is unresolvable, not last-wins.** Two sources spelling one number
(`0001-a.md`, `0001-b.md`) leave `ADR-0001` in prose naming one of two records. Mapping it anyway
points every citation at whichever twin the listing yielded last, and no lint catches it because
the id still resolves. So the number is left out of the remap, neither twin's citations are
rewritten, and the command prints `unresolved: ADR-NNNN is held by N source files; rewrite its
citations by hand`, in `--dry-run` too -- the refusal to guess `reg renumber` also makes.
