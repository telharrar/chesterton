#!/usr/bin/env python3
"""importer.py -- read an existing ADR directory into records, keeping every number it can.

Three formats cover nearly every `docs/adr/` in the wild:

* minimal -- `0001-slug.md`, an H1, one paragraph, optional `status:` frontmatter,
             optional `## Consequences` (what the `domain-modeling` skill writes)
* nygard  -- `## Status`, `## Context`, `## Decision`, `## Consequences` (adr-tools)
* madr    -- frontmatter `status`/`date`, `## Context and Problem Statement`,
             `## Considered Options`, `## Decision Outcome`

None carries anchors. A record is imported with the anchors its text names and
exists in the tree, and an `imported:` field that turns "no anchor" and "no
falsifier" into one warning until a human removes it. A falsifier is never
invented.
"""
from __future__ import annotations

import os
import re
from dataclasses import dataclass, field

from . import anchors
from . import record as record_mod

__all__ = ["FORMATS", "Parsed", "Plan", "detect", "parse", "find_anchors",
           "status_to_disposition", "already_imported", "plan", "renumber_table",
           "duplicate_numbers", "write"]

FORMATS = ("minimal", "nygard", "madr")

_H1 = re.compile(r"^#\s+(.+?)\s*$", re.MULTILINE)
_LEADING_NUM = re.compile(r"^(?:ADR-)?\d{1,6}[.:)]?\s+")
_HEADING = re.compile(r"^##\s+(.+?)\s*$", re.MULTILINE)
_DATE_LINE = re.compile(r"^Date:\s*(\d{4}-\d{2}-\d{2})", re.MULTILINE | re.IGNORECASE)
_SUPERSEDED = re.compile(r"superseded\s+by\s+(?:\[)?(?:ADR-)?0*(\d{1,6})", re.IGNORECASE)
#: A citation written as an id. Unambiguous: nothing else in prose is spelled
#: `ADR-` followed by digits.
_ID_REF = re.compile(r"\bADR-0*(\d{1,6})\b")
#: A citation written as a markdown LINK to a sibling file. This one is
#: ambiguous by itself and must never be trusted on shape alone: `[the 2024
#: report](2024-report.md)` matches it exactly, and reading that as a citation
#: of ADR-2024 invents a reference the author never made -- which surfaces as a
#: `dangling-reference` ERROR pointing at prose that was correct. So both
#: consumers gate on the target NAMING A FILE IN THE IMPORT SET: `parse` only
#: counts it when the caller supplies that set, and `_rewrite_refs` rewrites
#: only targets it can map to a destination filename. Group 1 is the whole
#: target, group 2 the number.
_LINK_REF = re.compile(r"\((0*(\d{1,6})-[^)\s/]+\.md)\)")
#: A `legacy_id:` as it is stored -- `ADR-0001`, or a bare number from a
#: hand-written record. Read with the SAME leading-zero tolerance as a
#: filename, because the two are compared against each other.
_LEGACY_ID = re.compile(r"^(?:[A-Z]{2,8}-)?0*(\d{1,6})$")
#: The number a source FILENAME spells, which is the number the citations in
#: every other repository already use. One copy, because `renumber_table` has
#: to read it exactly as `plan` did: two spellings of "which number was this"
#: is how a remap table and the plans it describes drift apart.
_FILE_NUM = re.compile(r"^(?:ADR-)?(\d{1,6})")
# Path-like tokens: contain a slash, or end in a common source extension.
_PATHISH = re.compile(r"(?<![\w/:])((?:[\w.-]+/)+[\w.-]+|[\w-]+\.(?:sh|py|js|ts|go|rs|rb|java|c|h|cpp|yaml|yml|toml|json|md))\b")


@dataclass
class Parsed:
    title: str
    status: str | None
    date: str | None
    reason: str
    body: str
    refs: list = field(default_factory=list)
    superseded_by: int | None = None
    #: The number the source said replaced it, when `plan` could not say which
    #: record that number now is -- see `_resolve_superseded_by`. Set only
    #: after `superseded_by` has been cleared, so a caller never sees both.
    superseded_unresolved: int | None = None
    #: Numbers the body or reason cites that `plan` could not say which record
    #: they now are, excluding numbers two sources share (those are reported
    #: once, by `duplicate_numbers`). `write` leaves each as a backticked
    #: specimen -- see `_rewrite_refs`.
    unresolved_refs: list = field(default_factory=list)


@dataclass
class Plan:
    src: str
    dst: str
    id: str
    number: int
    legacy_number: int | None
    disposition: str
    legacy_status: str | None
    anchors: list
    fmt: str
    parsed: Parsed | None
    skipped_reason: str | None = None


def _split_front(text: str) -> tuple[dict, str]:
    """The `---` block as {key: str} (a flat subset is enough), and the rest."""
    if not text.startswith("---\n"):
        return {}, text
    end = text.find("\n---", 4)
    if end < 0:
        return {}, text
    meta: dict = {}
    for line in text[4:end].splitlines():
        if ":" in line and not line.startswith((" ", "-")):
            k, v = line.split(":", 1)
            meta[k.strip().lower()] = v.strip().strip("'\"")
    return meta, text[end + 4:].lstrip("\n")


def _sections(body: str) -> dict[str, str]:
    """{heading text lower: section text}, for `## ` headings."""
    out: dict[str, str] = {}
    matches = list(_HEADING.finditer(body))
    for i, m in enumerate(matches):
        start = m.end()
        end = matches[i + 1].start() if i + 1 < len(matches) else len(body)
        out[m.group(1).strip().lower()] = body[start:end].strip()
    return out


#: A line that is markup rather than prose: a bullet, a numbered item, a
#: blockquote or a heading.
_NOT_PROSE = re.compile(r"^\s*(?:[-*+]\s|\d+[.)]\s|>|#)")


def _first_paragraph(text: str) -> str:
    """The first run of PROSE, with any markup lines above it dropped.

    Line-wise rather than paragraph-wise, because MADR's own template puts the
    options list inside `## Decision Outcome` and a reader writes it either
    way -- blank line before the sentence or not. Taking the paragraph whole
    made `reason: * keep it * drop it` the recorded reason of the decision,
    which is the options list rendered as the answer to "why".
    """
    for para in re.split(r"\n\s*\n", text.strip()):
        lines = para.splitlines()
        while lines and _NOT_PROSE.match(lines[0]):
            lines.pop(0)
        para = " ".join(" ".join(lines).split())
        if para:
            return para
    return ""


def detect(text: str) -> str:
    meta, rest = _split_front(text)
    secs = _sections(rest)
    if "status" in meta and "decision outcome" in secs:
        return "madr"
    if "status" in secs and "decision" in secs:
        return "nygard"
    return "minimal"


def parse(text: str, fmt: str, src_files: "set[str] | None" = None) -> Parsed | None:
    """Read one foreign ADR. ``src_files`` is every filename in the source dir.

    Without it a markdown link is NOT counted as a reference -- see `_LINK_REF`.
    Fail-closed on purpose: a missed citation is a rewrite a human has to make
    by hand, an invented one is a lint error against prose that was right.
    """
    meta, rest = _split_front(text)
    m = _H1.search(rest)
    if not m:
        return None
    title = _LEADING_NUM.sub("", m.group(1)).strip()
    body = rest[m.end():].strip("\n")
    secs = _sections(body)
    status = meta.get("status")
    date = meta.get("date")
    dm = _DATE_LINE.search(body)
    if not date and dm:
        date = dm.group(1)
    if fmt == "nygard":
        status = status or _first_paragraph(secs.get("status", "")) or None
        reason = _first_paragraph(secs.get("decision", ""))
    elif fmt == "madr":
        reason = _first_paragraph(secs.get("decision outcome", ""))
    else:
        reason = _first_paragraph(body)
    refs = {int(n) for n in _ID_REF.findall(rest)}
    for target, digits in _LINK_REF.findall(rest):
        if src_files and target in src_files:
            refs.add(int(digits))
    refs = sorted(refs)
    sup = _SUPERSEDED.search(status or "") or _SUPERSEDED.search(rest)
    return Parsed(title, status, date, reason, body + "\n", refs,
                  int(sup.group(1)) if sup else None)


def status_to_disposition(status: str | None) -> tuple[str, str | None]:
    """(disposition, legacy_status). Unknown statuses stay `proposed` and keep the original."""
    s = (status or "").strip().lower()
    if not s:
        # No status at all means the decision is in force: the minimal format
        # calls `status` optional and "useful when decisions are revisited".
        return "accepted", None
    if s.startswith("proposed"):
        return "proposed", None
    if s.startswith("accepted"):
        return "accepted", None
    if s.startswith("superseded"):
        return "superseded", None
    return "proposed", status.strip()


def already_imported(store) -> tuple[dict, dict]:
    """(title lowered -> id, legacy number -> id), over records carrying `imported:`.

    What a SECOND `reg import` over the same source directory needs, and the
    reason it needs it: the skip test the importer already had reads the source
    file, so it only holds where the source is gone -- renamed in place, or
    removed with `--remove-source`. Sources left standing anywhere else were
    read again, and since their old numbers are now held by the records written
    from them, every one of them landed a SECOND time as a new record with a new
    number. Running the adoption command twice doubled the registry, silently.

    Two keys because two different things survive a first import, and neither
    survives every path. The H1 became the record's `title` verbatim, which
    covers the ordinary case; a source whose number COLLIDED had that number
    written to `legacy_id`, which covers a source whose H1 was edited since.
    Only records carrying `imported:` are indexed -- a hand-written record that
    happens to share a title is not evidence of an import.

    Neither key is a checksum, so this is evidence and not proof: a genuinely
    new ADR whose title matches an imported one is skipped until `--force`.
    That direction is the safe one -- the alternative is a doubled registry
    nobody asked for -- and the skip is printed with the id it matched.
    """
    titles: dict = {}
    legacy: dict = {}
    for rec in store.records:
        if "imported" not in rec.meta:
            continue
        key = rec.title.strip().lower()
        if key:
            titles.setdefault(key, rec.id)
        m = _LEGACY_ID.match(str(rec.meta.get("legacy_id", "")).strip())
        if m:
            legacy.setdefault(int(m.group(1)), rec.id)
    return titles, legacy


def find_anchors(text: str, root: str, exclude_dirs: list[str]) -> list[str]:
    out: list[str] = []
    for m in _PATHISH.finditer(text):
        rel = anchors.norm_rel(m.group(1))
        if any(rel == d or rel.startswith(d.rstrip("/") + "/") for d in exclude_dirs):
            continue
        full = os.path.join(root, rel)
        if os.path.isfile(full) and rel not in out:
            out.append(rel)
    return out


def _git_first_date(root: str, rel: str) -> str | None:
    import subprocess
    try:
        out = subprocess.run(["git", "-C", root, "log", "--diff-filter=A", "--format=%as", "--", rel],
                             stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=10, check=True)
    except (OSError, subprocess.CalledProcessError, subprocess.TimeoutExpired):
        return None
    lines = out.stdout.decode().split()
    return lines[-1] if lines else None


def plan(store, src_dir: str, fmt: str, force: bool = False) -> list[Plan]:
    """One Plan per .md under src_dir (README.md skipped), numbers kept unless taken.

    ``force`` imports a source this registry has already imported; without it
    such a source is skipped and named. See `already_imported`.
    """
    import datetime
    root = store.root
    src_rel = anchors.norm_rel(src_dir)
    # `dir_for_kind`, never `config.adr_dir`: an ABSENT or empty `adr_dir` is
    # the documented "no ADR directory" state, and `dir_for_kind` answers it
    # with `record_dirs[0]`. Reading the attribute gave "" instead, and
    # `os.path.join("", name)` is `name` -- every imported record written to
    # the REPOSITORY ROOT, where `Store.load` never walks and `reg lint`
    # reports "0 record(s), no findings" over the whole import.
    dest_dir = anchors.norm_rel(store.config.dir_for_kind("decision"))
    taken = store.taken_numbers()
    nxt = store.next_number()
    files = sorted(f for f in os.listdir(os.path.join(root, src_rel))
                   if f.endswith(".md") and f.lower() != "readme.md")
    plans: list[Plan] = []
    src_files = set(files)
    seen_titles, seen_legacy = ({}, {}) if force else already_imported(store)
    # Pass 1: read everything, reserve every old number that is FREE, so a
    # collider is never handed a number a later file in the set already holds.
    loaded: list[tuple[str, str, str, "Parsed | None", "int | None", "str | None"]] = []
    for name in files:
        rel = os.path.join(src_rel, name)
        with open(os.path.join(root, rel), "r", encoding="utf-8", errors="replace") as fh:
            text = fh.read()
        meta, _ = _split_front(text)
        if "id" in meta and "kind" in meta:
            loaded.append((rel, text, "", None, None, None))  # already a reg record: skipped
            continue
        f = detect(text) if fmt == "auto" else fmt
        parsed = parse(text, f, src_files)
        m = _FILE_NUM.match(name)
        old = int(m.group(1)) if m else None
        # BEFORE the number bookkeeping below, so a source this registry has
        # already imported reserves nothing and shifts nobody: a skipped file
        # must leave the run identical to the one where it was not there.
        hit = None
        if parsed is not None:
            hit = seen_titles.get(parsed.title.strip().lower())
            if hit is None and old is not None:
                hit = seen_legacy.get(old)
        loaded.append((rel, text, f, parsed, old,
                       f"already imported as {hit}" if hit else None))
    olds = [old for _, _, _, parsed, old, skip in loaded
            if parsed is not None and old is not None and not skip]
    keep = {old for old in olds if old not in taken and olds.count(old) == 1}
    taken |= keep
    nxt = max(nxt, max(taken, default=0) + 1)
    # Pass 2: plan each file.
    for rel, text, f, parsed, old, skip in loaded:
        if f == "" and parsed is None:
            plans.append(Plan(rel, "", "", 0, None, "", None, [], "", None, "already a reg record"))
            continue
        if parsed is None:
            plans.append(Plan(rel, "", "", 0, None, "", None, [], f, None, "no H1 title"))
            continue
        if skip:
            plans.append(Plan(rel, "", "", 0, None, "", None, [], f, None, skip))
            continue
        if old is not None and old in keep:
            number, legacy = old, None
        else:
            number, legacy = nxt, old
            nxt += 1
            taken.add(number)
        disposition, legacy_status = status_to_disposition(parsed.status)
        anchs = find_anchors(text, root, [src_rel, dest_dir] + list(store.config.all_dirs))
        dst = os.path.join(dest_dir, record_mod.filename_for("decision", number, parsed.title))
        plans.append(Plan(rel, dst, record_mod.format_id("decision", number), number, legacy,
                          disposition, legacy_status, anchs, f, parsed))
    # ONE table, derived from the finished plans by the function the write half
    # calls. Accumulating a second one here is how a remap and the plans beside
    # it drift: this one has to agree with `renumber_table` about a duplicated
    # old number, which neither maps (see there).
    table = renumber_table(plans)
    dupes = duplicate_numbers(plans)
    prior = _prior_import_numbers(store)
    for p in plans:
        if p.parsed is not None:
            p.parsed.refs = [table.get(n, n) for n in p.parsed.refs]
            if p.parsed.superseded_by is not None:
                n = p.parsed.superseded_by
                p.parsed.superseded_by = _resolve_number(n, table, dupes, prior)
                if p.parsed.superseded_by is None:
                    p.parsed.superseded_unresolved = n
            cited = {int(n) for text in (p.parsed.body, p.parsed.reason)
                     for n in _ID_REF.findall(text)}
            p.parsed.unresolved_refs = sorted(
                n for n in cited
                if n not in dupes and _resolve_number(n, table, dupes, prior) is None)
            if not p.parsed.date:
                p.parsed.date = _git_first_date(root, p.src) or datetime.date.today().isoformat()
    return plans


def _prior_import_numbers(store) -> dict[int, list[int]]:
    """old ADR number -> numbers of the IMPORTED decisions that were cited by it.

    What an earlier `reg import` left behind: a record that kept its number
    was cited by that number, one that collided by its `legacy_id`. A list,
    because two records can claim the same old number (one kept it, a later
    import's collider carries it as `legacy_id`) and then it names neither.
    """
    prior: dict[int, list[int]] = {}
    for rec in store.records:
        if "imported" not in rec.meta or rec.kind_name != "decision":
            continue
        m = _LEGACY_ID.match(str(rec.meta.get("legacy_id", "")).strip())
        old = int(m.group(1)) if m else rec.number
        prior.setdefault(old, []).append(rec.number)
    return prior


def _resolve_number(n: int, table: dict[int, int], dupes: dict[int, int],
                    prior: dict[int, list[int]]) -> int | None:
    """The record number an old citation of N now names, or None for unknown.

    One resolver for both places a source names another ADR by number: its
    `superseded by N` and the `ADR-000N` citations in its prose. The two used
    to differ, and the prose half carried an unknown N across unchanged, onto
    whatever record held N here (TODO-0441).

    `N` is a number in the SOURCE repository's numbering. It says which record
    it is only where this run or an earlier import can vouch for it: a source
    in this import set (through `table`, which already leaves out a number two
    sources spell), or exactly one record an earlier import wrote from it.
    Anything else -- most often a replacement whose source was never imported
    -- used to be carried across unchanged, so `superseded_by: ADR-000N`
    landed on whichever unrelated record held that number here, and lint
    passed it because the id resolves. None instead: the field is left out,
    `reg import` names the source, and lint's missing-`superseded_by` error
    (which `imported:` does not soften) keeps it in front of a human.
    """
    if n in table:
        return table[n]
    if n in dupes:
        return None
    hits = prior.get(n, [])
    return hits[0] if len(hits) == 1 else None


def renumber_table(plans: list[Plan]) -> dict[int, int]:
    """old number -> new number, over the plans that will actually be written.

    Re-derived from the plans rather than returned alongside them, so there is
    one object to pass around and no way to hand a caller a table that describes
    a different run than the plans beside it. ``plan`` already applied it to
    every intra-set reference; the write half needs it again for the citations
    that live OUTSIDE the imported set -- prose, code comments, another
    repository's links -- which only a human can be shown, never rewritten here.

    A kept number maps to itself: an identity entry is the answer to "what did
    0002 become", and leaving it out would make a caller read "unknown" as
    "unchanged" by accident rather than by contract. A source file whose name
    spells no number contributes nothing, because there is no old citation of it
    to remap.

    A number TWO source files both spell is left out entirely, and that is the
    one case where "unknown" is the honest answer: `ADR-0001` in somebody's
    prose names one of two records and nothing here can say which. Mapping it
    would silently point every stale citation at whichever twin the directory
    listing happened to yield last, which is a wrong answer wearing a right
    one's clothes. `duplicate_numbers` is what a caller shows the operator
    instead.
    """
    table: dict[int, int] = {}
    dupes = duplicate_numbers(plans)
    for p in plans:
        old = _old_number(p)
        if old is None or old in dupes:
            continue
        table[old] = p.number
    return table


def _old_number(p: Plan) -> int | None:
    """The number this plan's SOURCE was cited by, or None. Skipped plans: None."""
    if p.skipped_reason or p.parsed is None:
        return None
    if p.legacy_number is not None:
        return p.legacy_number
    m = _FILE_NUM.match(os.path.basename(p.src))
    return int(m.group(1)) if m else None


def duplicate_numbers(plans: list[Plan]) -> dict[int, int]:
    """old number -> how many source files spell it, for the ones more than one does."""
    counts: dict[int, int] = {}
    for p in plans:
        old = _old_number(p)
        if old is not None:
            counts[old] = counts.get(old, 0) + 1
    return {n: c for n, c in counts.items() if c > 1}


def write(store, plans: list[Plan], remove_source: bool = False) -> tuple[list[str], list[tuple[str, str]]]:
    """Write every planned record. Returns (paths written, baseline entries added).

    The second half of the return is requirement A and is not bookkeeping: an
    imported `reason` is prose somebody else wrote years ago, and this
    repository's `field_budget` ratchet makes any over-budget field NOT named in
    `.reg/budget-baseline` a BLOCKING error. Without grandfathering here, the
    first thing an adopting repository would get from `reg import` is a
    pre-commit that refuses its own adoption commit over sentence length. So
    every over-budget field this run created joins the baseline as it is
    written, and the count is printed -- grandfathered, never hidden.
    """
    import datetime
    written: list[str] = []
    # Every number any live source cites, resolved ONCE and before anything is
    # written: an earlier import is read from the registry as it stood, so this
    # run's own records can never vouch for a number.
    remap = renumber_table(plans)
    dupes = duplicate_numbers(plans)
    prior = _prior_import_numbers(store)
    cited = {int(n) for p in plans if p.parsed is not None and not p.skipped_reason
             for text in (p.parsed.body, p.parsed.reason) for n in _ID_REF.findall(text)}
    table = {n: _resolve_number(n, remap, dupes, prior) for n in cited}
    dest_dir = anchors.norm_rel(store.config.dir_for_kind("decision"))
    today = datetime.date.today().isoformat()
    live = [p for p in plans if not p.skipped_reason and p.parsed is not None]
    # Source basename -> destination basename, so a markdown link is rewritten
    # to the name the file ACTUALLY has rather than to a number spliced into
    # the old slug: `filename_for` slugifies the TITLE, which is not always
    # what the old filename spelled.
    link_map = {os.path.basename(p.src): os.path.basename(p.dst) for p in live}
    # The back half of each supersession (TODO-0430): lint refuses one written
    # on the old record only, so the replacement must list what it replaces.
    # A replacement in this set gets it in its header below; one an EARLIER
    # import wrote is already on disk and is completed after the loop.
    backrefs: dict[int, list[str]] = {}
    for p in live:
        if p.disposition == "superseded" and p.parsed.superseded_by is not None:
            backrefs.setdefault(p.parsed.superseded_by, []).append(p.id)
    in_set = {p.number for p in live}
    recs = []
    for p in live:
        meta: dict[str, object] = {
            "id": p.id, "kind": "decision", "title": p.parsed.title,
            "disposition": p.disposition,
        }
        if p.parsed.reason:
            # The SAME rewrite as the body, and not a nicety: `reason` is prose
            # lifted out of the source, so it carries the source's citations.
            # Rewriting one and not the other left `reason: ... see ADR-0001`
            # beside a body saying ADR-0003 -- and nothing catches it, because
            # `dangling-reference` scans bodies: the id still resolves, to the
            # wrong record. `legacy_status` is deliberately NOT rewritten; it is
            # a status word, not prose, and must stay the string it was.
            meta["reason"] = _rewrite_refs(p.parsed.reason, table, link_map)
        if p.disposition == "superseded" and p.parsed.superseded_by is not None:
            meta["superseded_by"] = record_mod.format_id("decision", p.parsed.superseded_by)
        if backrefs.get(p.number):
            meta["supersedes"] = list(backrefs[p.number])
        if p.anchors:
            # No `affects: []` branch: the frontmatter subset has no empty-list
            # spelling, so an unanchored record OMITS the key and `imported:`
            # is what stops the linter calling that an error.
            meta["affects"] = list(p.anchors)
        meta["created"] = p.parsed.date or today
        meta["imported"] = today
        if p.legacy_number is not None:
            meta["legacy_id"] = record_mod.format_id("decision", p.legacy_number)
        if p.legacy_status:
            meta["legacy_status"] = p.legacy_status
        rec = record_mod.Record(meta=meta, body=_rewrite_refs(p.parsed.body, table, link_map))
        rec.number, rec.prefix = p.number, "ADR"
        # `overwrite` only where destination and source are the SAME file -- a
        # source already named `ADR-0001-<its own slug>.md`, which is an
        # in-place conversion and not a collision. Every other path keeps
        # `store.write`'s write-once default, so a destination that already
        # holds a record refuses instead of destroying it.
        src_full = os.path.join(store.root, p.src)
        same = os.path.abspath(os.path.join(store.root, p.dst)) == os.path.abspath(src_full)
        store.write(rec, p.dst, overwrite=same)
        written.append(p.dst)
        recs.append(rec)
    for number, olds in backrefs.items():
        if number in in_set:
            continue
        for succ in store.get(record_mod.format_id("decision", number)):
            meta = dict(succ.meta)
            meta["supersedes"] = succ.supersedes + [o for o in olds if o not in succ.supersedes]
            meta["updated"] = today
            store.write(record_mod.Record(meta=meta, body=succ.body, path=succ.path,
                                          number=succ.number, prefix=succ.prefix),
                        overwrite=True)
            written.append(succ.path)
    # ORDER: every record, then the baseline, then -- last of all -- the
    # sources. Nothing is destroyed until everything that can be recreated from
    # the sources has been, so a failure at any point leaves a state the same
    # command can simply be run again against. Grandfathering after the unlinks
    # was the one gap: it would leave the records written, the sources gone and
    # the baseline unwritten, which is the one shape a re-run cannot repair --
    # the prose it had to grandfather is no longer in a source directory to
    # import, and the next `reg lint` blocks on `field-too-long-new`.
    grandfathered = _grandfather(store, recs)
    for p in live:
        src_full = os.path.join(store.root, p.src)
        in_place = anchors.norm_rel(os.path.dirname(p.src)) == dest_dir
        # Full paths, not basenames: `legacy/ADR-0001-x.md` and
        # `docs/adr/ADR-0001-x.md` share a name and are two different files, and
        # comparing names would leave the source behind under --remove-source.
        if (in_place or remove_source) and \
                os.path.abspath(src_full) != os.path.abspath(os.path.join(store.root, p.dst)):
            os.unlink(src_full)
    return written, grandfathered


def _grandfather(store, recs: list) -> list[tuple[str, str]]:
    """Add every over-budget field these records carry to `.reg/budget-baseline`.

    Additive: entries already there are preserved, because this file is the
    repository's own record of what it decided to live with and an import has
    no business pruning it (`reg lint --write-baseline` is the prune).
    """
    limit = store.config.field_budget
    if not limit:
        # A zero budget disables the rule, and disabled means SILENT -- writing
        # a baseline here would hand `--write-baseline` a file to delete the
        # moment somebody turns the budget back on. See reglib/budget.py.
        return []
    from . import budget as budget_mod
    new = {(rec.id, key) for rec in recs for key in store.config.field_budget_fields
           if isinstance(rec.meta.get(key), str) and len(rec.meta[key]) > limit}
    existing = budget_mod.load_baseline(store.root)
    added = sorted(new - existing)
    if added:
        budget_mod.write_baseline(store.root, existing | set(added))
    return added


def _rewrite_refs(body: str, table: "dict[int, int | None]", link_map: dict[str, str]) -> str:
    """Carry this import's citations across: `ADR-0001` by number, links by name.

    ``table`` maps each old number to the record it now is, or to None when
    nothing can say (`_resolve_number`). An unknown citation is written as a
    backticked specimen, which lint and `reg refs` do not read as a citation:
    left bare, it resolves to whatever record holds that number HERE, and the
    id resolving is exactly why lint cannot see it (TODO-0441). The import run
    names each one, so the neutralised text is a worklist, not a silence.
    """
    from . import lint as lint_mod
    # Code is already a specimen to lint, so an unknown id inside it is left as
    # it is: backticks of its own split the span (`grep `ADR-0002` log`) and
    # left the id bare in prose, citing whatever record holds that number here.
    code = lint_mod.code_ranges(body)

    def sub_id(m):
        n = int(m.group(1))
        new = table.get(n)
        if new is not None:
            return "ADR-%04d" % new
        if any(start <= m.start() < end for start, end in code):
            return m.group(0)
        return "`%s`" % m.group(0)

    def sub_link(m):
        new = link_map.get(m.group(1))
        return "(%s)" % new if new else m.group(0)

    return _LINK_REF.sub(sub_link, _ID_REF.sub(sub_id, body))
