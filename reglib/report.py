"""The pull-request report: what governs the code a change touches (ADR-0529).

`reg report --diff BASE` writes one Markdown document for a change: for each
file it touches, the records governing it, narrowed to the changed lines the
way the hook narrows an edit (ADR-0524), and the fallback-shaped lines it adds
with no record, drafted as `suggest` drafts them (ADR-0525). The shipped GitHub
Action posts it as one comment on the pull request and edits that comment on
every push, so a reviewer reads the reasons beside the diff.

Advisory, like scan: nothing here decides whether the change may merge. That
is `reg lint`, which the Action runs separately.

Rendering only. The caller gathers the records and drafts; this turns them
into text, so what is said and what is gathered can be tested apart.
"""
from __future__ import annotations

import re

#: The first line of every report: how the Action finds its own comment again.
MARKER = "<!-- chesterton:report -->"

#: GitHub refuses a comment over 65,536 characters. Past this, a record is
#: named instead of detailed -- never dropped (ADR-0147).
DEFAULT_BUDGET = 60_000

#: A reason or falsifier longer than this is clipped in the comment; the
#: record file is linked for the rest.
FIELD_CAP = 400

#: Records about the whole file, not the changed lines, are detailed inline up
#: to this many; past it they fold into one <details> block, each still detailed
#: inside it (ADR-0532). A one-line edit to a large file listed 33 records otherwise.
FILE_WIDE_INLINE = 3


def _clip(text: str, cap: int = FIELD_CAP) -> str:
    text = " ".join(str(text).split())
    return text if len(text) <= cap else text[: cap - 1].rstrip() + "…"


def _cell(text: str) -> str:
    """Text safe inside one Markdown line: no pipe tables broken, no HTML."""
    return (_clip(text).replace("<", "&lt;").replace(">", "&gt;"))


def _code(text: str) -> str:
    """Text as one inline code span, whatever it holds (TODO-0586).

    A file path is the pull-request author's to choose, and a backtick in it
    closed a plain `...` span, letting the rest of the name be read as
    Markdown or HTML. CommonMark ends a span only at a backtick run as long as
    the one that opened it, so the fence is one longer than any run inside,
    padded with a space when the text touches a backtick or a space at either
    end (the parser strips one from each side). Inside a span `<` is literal.
    A line break would end the heading, so it becomes a space."""
    text = str(text).replace("\r", " ").replace("\n", " ")
    runs = [len(m) for m in re.findall(r"`+", text)]
    fence = "`" * (max(runs, default=0) + 1)
    pad = " " if text[:1] in ("`", " ") or text[-1:] in ("`", " ") else ""
    return f"{fence}{pad}{text}{pad}{fence}"


def _spans(lines) -> str:
    """`12-14, 30` from a set of line numbers."""
    nums = sorted(lines)
    out, start, prev = [], None, None
    for n in nums:
        if start is None:
            start = prev = n
        elif n == prev + 1:
            prev = n
        else:
            out.append(f"{start}" if start == prev else f"{start}-{prev}")
            start = prev = n
    if start is not None:
        out.append(f"{start}" if start == prev else f"{start}-{prev}")
    return ", ".join(out)


class FileEntry:
    """What the report says about one changed file."""

    def __init__(self, path: str, *, lines=None, deleted: bool = False,
                 records=(), elsewhere=(), settled=(), scoped=()):
        self.path = path
        #: Added line numbers; None for a new file or one git cannot split.
        self.lines = lines
        self.deleted = deleted
        #: Records about the changed lines (or the whole file), in retrieval order.
        self.records = list(records)
        #: Records about other symbols in the file, named only.
        self.elsewhere = list(elsewhere)
        #: Records whose disposition the hook hides (done, superseded, ...).
        self.settled = list(settled)
        #: Ids among ``records`` that name a symbol in this file: they are
        #: about the changed lines, not the whole file.
        self.scoped = set(scoped)


class Override:
    """A record that was settled at the base and that the change removes,
    re-dispositions or rewrites the reason of (ADR-0556). ``old`` is its meta
    at the base; ``new`` its Record now, or None once it is gone; ``by`` the
    records now naming it under ``supersedes``."""

    def __init__(self, rid: str, old: dict, new=None, by=()):
        self.id = rid
        self.old = old
        self.new = new
        self.by = list(by)


def _override_lines(o: Override) -> list:
    """One override: what the record said, and what the change put in its place."""
    old_disp = str(o.old.get("disposition", ""))
    head = f"- **{o.id}** {_cell(o.old.get('title', ''))}: "
    old_reason = o.old.get("reason") or ""
    if o.new is None:
        head += f"`{old_disp}`, now removed"
    elif o.new.disposition != old_disp or o.new.superseded_by != str(o.old.get("superseded_by", "") or "").strip():
        head += f"`{old_disp}`, now `{o.new.disposition}`"
        if o.new.superseded_by:
            head += f" by {o.new.superseded_by}"
    else:
        head += "its reason was rewritten"
    out = [head]
    if old_reason:
        out.append(f"  - *it was kept because:* {_cell(old_reason)}")
    if o.old.get("reopen_when"):
        out.append(f"  - *it was to be reopened if:* {_cell(o.old['reopen_when'])}")
    if o.new is not None and o.new.meta.get("reason") and o.new.meta.get("reason") != old_reason:
        out.append(f"  - *it now says:* {_cell(o.new.meta['reason'])}")
    for r in o.by:
        if r.meta.get("reason"):
            out.append(f"  - *{r.id} says instead:* {_cell(r.meta['reason'])}")
    return out


def _size(lines) -> int:
    return sum(len(x) + 1 for x in lines)


def _item(r, ref, used: int, budget: int, named_only: list) -> list:
    """One record's lines, given ``used`` characters already written. Past the
    budget a record is named, never dropped (ADR-0147)."""
    item = [f"- **{ref(r.path, r.id)}** `{r.disposition}` {_cell(r.title)}"]
    if r.meta.get("reason"):
        item.append(f"  - *why kept:* {_cell(r.meta['reason'])}")
    if r.meta.get("reopen_when"):
        item.append(f"  - *reopens if:* {_cell(r.meta['reopen_when'])}")
    if used + _size(item) > budget:
        named_only.append(r.id)
        item = [f"- **{r.id}** `{r.disposition}` (over the comment budget: "
                f"`reg show {r.id}`)"]
    return item


def render(entries, drafts, *, base: str, version: str, link=None,
           budget: int = DEFAULT_BUDGET, overrides=()) -> str:
    """The Markdown report. ``entries`` are FileEntry objects, ``drafts`` the
    `suggest.Draft` objects for the added lines, ``link(path)`` an optional URL
    for a repository path, ``overrides`` the Override objects for settled
    records the change sets aside. A record governing several files is
    detailed under the first and pointed at from the rest."""
    link = link or (lambda path: None)

    def ref(path: str, text: str) -> str:
        url = link(path)
        return f"[{text}]({url})" if url else text

    governed = [e for e in entries if e.records or e.elsewhere or e.settled]
    ids = {r.id for e in entries for r in e.records}
    open_ids = {r.id for e in entries for r in e.records if r.is_open}
    out = [MARKER, "## Chesterton", ""]
    if ids:
        out.append(f"This change touches {len(entries)} file(s); {len(ids)} record(s) "
                   f"govern the code it changes. Read why each is there before "
                   f"undoing it.")
    else:
        out.append(f"This change touches {len(entries)} file(s), and no record governs "
                   f"the code it changes.")
    if overrides:
        out += ["", f"> **This change overrides {len(overrides)} record(s) that were settled.** "
                    f"Each was written to stop an edit like this one. Check that the change "
                    f"answers the reason it gave, not only that it gives a new one."]
    if open_ids:
        out += ["", f"> **{len(open_ids)} of them still need a decision:** "
                    f"{', '.join(sorted(open_ids))}."]
    if overrides:
        # First, and never cut for the budget: the superseded record's reason
        # is otherwise only "settled" in its file's section (ADR-0556).
        out += ["", f"### Records this change overrides ({len(overrides)})", ""]
        for o in overrides:
            out += _override_lines(o)
    shown: set = set()
    named_only: list = []
    for e in governed:
        head = f"### {_code(e.path)}"
        if e.deleted:
            head += " (deleted)"
        elif e.lines:
            word = "line" if len(e.lines) == 1 else "lines"
            head += f" ({word} {_spans(e.lines)})"
        block = ["", head, ""]
        again = [r.id for r in e.records if r.id in shown]
        fresh = [r for r in e.records if r.id not in shown]
        wide = [r for r in fresh if r.id not in e.scoped and not r.is_open]
        if len(wide) <= FILE_WIDE_INLINE:
            wide = []
        folded = {r.id for r in wide}
        for r in fresh:
            if r.id in folded:
                continue
            block += _item(r, ref, _size(out) + _size(block), budget, named_only)
            shown.add(r.id)
        if wide:
            block += ["", f"<details><summary>{len(wide)} more record(s) govern all of "
                          f"<code>{_cell(e.path)}</code>, not only the changed "
                          f"lines</summary>", ""]
            for r in wide:
                block += _item(r, ref, _size(out) + _size(block), budget, named_only)
                shown.add(r.id)
            block += ["", "</details>", ""]
        if again:
            block.append(f"- also governed by {', '.join(again)} (above)")
        if e.elsewhere:
            block.append(f"- about other functions in this file, not the changed lines: "
                         f"{', '.join(r.id for r in e.elsewhere)}")
        if e.settled:
            block.append(f"- settled: {', '.join(f'{r.id} ({r.disposition})' for r in e.settled)}")
        out += block

    used = _size(out)
    if drafts:
        sites = sum(len(d.sites) for d in drafts)
        out += ["", f"### Unrecorded fallbacks this change adds ({sites})", "",
                "Each line degrades quietly and has no record or `@reg` marker. If it is "
                "deliberate, record why; if not, make it fail loudly.", ""]
        for d in drafts:
            where = f" in {_code(d.symbol)}" if d.symbol else ""
            for s in d.sites:
                out.append(f"- {_code(f'{d.path}:{s.line_no}')}{where}: {_cell(s.gloss)} "
                           f"(`{s.rule_id}`)")
            if d.covering:
                out.append(f"  - {', '.join(d.covering)} already names this function; "
                           f"if it covers the line, mark it `{d.comment} @reg <its number>`.")
            draft = ["  <details><summary>draft record</summary>", "",
                     "  ```bash", f"  {d.command()}", "  ```", "  </details>"]
            if used + sum(len(x) + 1 for x in draft) <= budget:
                out += draft
                used += sum(len(x) + 1 for x in draft)
    out += ["", "---",
            f"<sub>reg {version}, against `{base}`. Advisory: `reg lint` is the gate. "
            f"`reg query --file PATH` shows every record on a file in full."
            + (f" {len(named_only)} record(s) were named, not detailed, to fit the comment."
               if named_only else "") + "</sub>"]
    return "\n".join(out) + "\n"
