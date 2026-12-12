#!/usr/bin/env python3
"""compact.py -- move an over-budget prose field's argument into the body.

Mechanical, deterministic, and deliberately not clever: the field becomes its
first sentence and the full original text is appended to the body under
`## <field>, in full`. Deciding what the SHORT, actionable form is would be a
language task; `reg` is stdlib-only and runs in a pre-commit hook, so that
rewrite is left to the agent (the skill tells it to read the worklist first) and
this is the fallback that always leaves the record lint-clean or untouched.

Three refusals are the reason this is safe to point an error message at, and
`_why_not` holds all of them. A field with no sentence boundary -- one
440-character clause -- has a "first sentence" that is still over budget, and
truncating it mid-clause would trade an honest warning for a field that reads as
finished and is not. A field that already IS its first sentence has nothing to
move. And a field whose record was compacted once and whose prose was rewritten
by hand since is the one that BITES: the body append is guarded on the heading,
so without that third refusal the field would be truncated while the body kept
the OLD text, and the new prose would exist nowhere. Every refusal REPORTS and
leaves the record exactly as it was.

The heading guard also makes `apply` idempotent, which matters because the
natural way to use this is to re-run it over `--all` after each hand-rewrite.
"""
from __future__ import annotations

import re
from dataclasses import dataclass

from . import budget as budget_mod

__all__ = ["Item", "first_sentence", "heading", "plan", "apply"]

# A sentence ends at . ! or ? and a space, but not after an abbreviation: a
# split at any ". " cut "Retry with backoff, e.g. three attempts" to "... e.g."
# and wrote that fragment as the field the hook delivers.
_BOUNDARY = re.compile(r"(?<=[.!?])\s+")
_ABBREVIATIONS = frozenset(("e.g.", "i.e.", "vs.", "cf.", "approx.", "no.", "fig."))


def _norm(text: str) -> str:
    """Whitespace-collapsed, for comparing a field against the copy in the body.

    The two are never byte-identical: the field went through the frontmatter
    renderer and the body copy was `.strip()`ed on the way in, so a comparison
    on raw text would read "rewritten since" off a trailing newline.
    """
    return " ".join(str(text).split())


def first_sentence(text: str) -> str:
    text = " ".join(text.split())
    for m in _BOUNDARY.finditer(text):
        if text[:m.start()].rsplit(" ", 1)[-1].lower() not in _ABBREVIATIONS:
            return text[:m.start()]
    return text


def heading(field: str) -> str:
    return f"## {field}, in full"


@dataclass
class Item:
    rec: object
    field: str
    length: int
    budget: int
    keep: str
    #: The field's full text as it was at plan time. Snapshotted rather than
    #: re-read from `rec.meta`, which `apply` mutates: an Item has to keep
    #: answering the same way before and after the rewrite it describes.
    original: str = ""
    #: Empty when this item can be applied; otherwise the sentence `cmd_compact`
    #: prints. Decided once, in `plan`, because the three refusals need the body
    #: and the original text, and a property that re-derived them would answer
    #: differently depending on when it was asked.
    reason_not_applicable: str = ""

    @property
    def applicable(self) -> bool:
        return not self.reason_not_applicable


def _why_not(rec, field: str, keep: str, original: str, budget: int) -> str:
    """The refusals, in the order a reader needs them. Empty string means apply it."""
    # No boundary to split on: the "first sentence" is the whole clause and is
    # still over budget. Truncating it mid-clause would trade an honest warning
    # for a field that reads as finished and is not.
    if len(keep) > budget:
        return (f"first sentence is {len(keep)} chars, still over {budget}; "
                f"not applied -- rewrite it by hand")
    # The field ALREADY is its first sentence (only whitespace differs), so a
    # rewrite would churn the record and move no text.
    if keep == _norm(original):
        return "already its first sentence; nothing to move"
    # THE ONE THAT DESTROYS PROSE IF IT IS MISSING. The body append is guarded
    # on the heading, so a record compacted once already has it -- and a field
    # rewritten by hand since, still over budget, would then be truncated to its
    # first sentence while the body kept the OLD text. The new prose would exist
    # nowhere. `compact` leaves a record lint-clean or untouched, never shorter
    # and poorer, so this is a refusal rather than a second appended section:
    # which of the two texts is current is a judgement this module will not make.
    body = rec.body
    if heading(field) in body and _norm(original) not in _norm(body):
        return ('compacted before and rewritten since; rewrite it by hand, or delete the '
                f'"{heading(field)}" section and rerun')
    return ""


def plan(store, ids: list[str] | None) -> list[Item]:
    """The worklist: one Item per over-budget field, `ids=None` meaning all of them.

    Reads the body of every over-budget record, which `over_budget` alone does
    not: the compacted-and-rewritten refusal is a property of the body, and an
    Item that could not answer it would send `apply` at a field it must not
    touch. `record.BodyUnreadable` propagates -- `cmd_compact` names the record.
    """
    overs = budget_mod.over_budget(store)
    if ids is not None:
        wanted = {r.id for tok in ids for r in store.get(tok)}
        overs = [o for o in overs if o.rec.id in wanted]
    items: list[Item] = []
    for o in overs:
        original = str(o.rec.meta[o.field])
        keep = first_sentence(original)
        items.append(Item(o.rec, o.field, o.length, o.budget, keep, original,
                          _why_not(o.rec, o.field, keep, original, o.budget)))
    return items


def apply(store, items: list[Item]) -> list[str]:
    """Rewrite each applicable item's record once; returns the paths written."""
    # Grouped by record because one record can hold two over-budget fields, and
    # `store.write` rewrites the whole file: writing per item would read the
    # second field's record back from an in-memory copy that already has the
    # first field's edit, or -- worse, depending on order -- drop it.
    written: list[str] = []
    by_rec: dict[str, list[Item]] = {}
    for it in items:
        if it.applicable:
            by_rec.setdefault(it.rec.path, []).append(it)
    for path, group in by_rec.items():
        rec = group[0].rec
        body = rec.body.rstrip("\n")
        for it in group:
            full_text = it.original
            if heading(it.field) not in body:
                # Re-stripped per section, not once before the loop: a record
                # with two over-budget fields appends twice, and the first
                # append leaves the trailing newline that would otherwise make
                # the second section land after a double blank line.
                body = body.rstrip("\n") + f"\n\n{heading(it.field)}\n\n{full_text.strip()}\n"
            rec.meta[it.field] = it.keep
        rec.body = body.rstrip("\n") + "\n"
        store.write(rec, overwrite=True)
        written.append(path)
    return written
