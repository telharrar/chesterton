#!/usr/bin/env python3
"""tombstones.py -- `.reg/tombstones`: the records that were retired, one line each.

A record leaves the registry by `reg retire`, which deletes its file. What has
to survive the file is its NUMBER: allocation takes the maximum over what is on
disk, so deleting the newest record would hand its number to the next one while
commits, comments and other records still cite it. One committed line per
retired record keeps the number taken, lets a prose citation of it resolve, and
tells `reg show` where git still has the text.

The format is tab-separated, one record per line, behind `#` comments:

    ID  removed  disposition  path  replaced_by|-  title

A line that does not parse is an ERROR, never skipped: a skipped line is a
number allocation can no longer see, which is the one failure this file exists
to prevent. Writes are parsed back before they land, as every record is
(ADR-0149).
"""
from __future__ import annotations

import os
import re
from dataclasses import dataclass

from . import atomic
from . import record as record_mod

__all__ = ["TOMBSTONES_PATH", "Tombstone", "load", "parse_text", "format_line", "append"]

TOMBSTONES_PATH = ".reg/tombstones"

_HEADER = ("# reg tombstones: records removed with `reg retire`. Their numbers are never\n"
           "# reissued; git keeps their text. One line each, tab-separated:\n"
           "# id, removed date, disposition at removal, path, replaced-by (or -), title.\n")

_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
_FIELDS = 6


@dataclass(frozen=True)
class Tombstone:
    id: str
    number: int
    removed: str
    disposition: str
    path: str
    replaced_by: str
    title: str


def _parse(line: str) -> tuple[Tombstone | None, str | None]:
    parts = line.split("\t")
    if len(parts) != _FIELDS:
        return None, f"expected {_FIELDS} tab-separated fields, found {len(parts)}"
    rid, removed, disposition, path, replaced, title = parts
    parsed = record_mod.parse_id(rid)
    kind = record_mod.kind_for_prefix(parsed[0]) if parsed and parsed[0] else None
    if not kind or record_mod.format_id(kind.name, parsed[1]) != rid:
        return None, f"{rid!r} is not a record id (PREFIX-NNNN)"
    if not _DATE_RE.match(removed):
        return None, f"removed date {removed!r} is not YYYY-MM-DD"
    if not disposition or not path or not title:
        return None, "disposition, path and title must not be empty"
    if replaced != "-":
        rp = record_mod.parse_id(replaced)
        if not rp or not rp[0]:
            return None, f"replaced-by {replaced!r} is neither a record id nor -"
    return Tombstone(rid, parsed[1], removed, disposition, path,
                     "" if replaced == "-" else replaced, title), None


def load(root: str) -> tuple[list[Tombstone], list[tuple[int, str]]]:
    """Every tombstone, and every line that could not be read as `(line_no, message)`.

    A missing file is no tombstones and no error. An unreadable FILE is one
    error on line 0: allocation must not proceed as if it were empty.
    """
    path = os.path.join(root, TOMBSTONES_PATH)
    try:
        with open(path, "r", encoding="utf-8") as fh:
            lines = fh.read().split("\n")
    except FileNotFoundError:
        return [], []
    except (OSError, UnicodeDecodeError) as exc:
        return [], [(0, f"cannot read {TOMBSTONES_PATH}: {exc}")]
    return parse_text("\n".join(lines))


def parse_text(text: str) -> tuple[list[Tombstone], list[tuple[int, str]]]:
    """`load` without the file: the same reading of a tombstones text from anywhere
    (a ref's tree, for allocation that consults other branches)."""
    out: list[Tombstone] = []
    errors: list[tuple[int, str]] = []
    for n, line in enumerate(text.split("\n"), 1):
        if not line.strip() or line.startswith("#"):
            continue
        t, err = _parse(line)
        if err:
            errors.append((n, err))
        else:
            out.append(t)
    return out, errors


def format_line(t: Tombstone) -> str:
    for name in ("id", "removed", "disposition", "path", "replaced_by", "title"):
        value = getattr(t, name)
        if "\t" in value or "\n" in value or "\r" in value:
            raise ValueError(f"tombstone {name} may not contain a tab or a line break")
    return "\t".join([t.id, t.removed, t.disposition, t.path, t.replaced_by or "-", t.title])


def append(root: str, t: Tombstone) -> None:
    """Add one line, atomically, and refuse unless the result reads back to `t`."""
    path = os.path.join(root, TOMBSTONES_PATH)
    line = format_line(t)
    try:
        with open(path, "r", encoding="utf-8") as fh:
            text = fh.read()
    except FileNotFoundError:
        text = _HEADER
    if text and not text.endswith("\n"):
        text += "\n"
    text += line + "\n"
    back, err = _parse(line)
    if err or back != t:
        raise ValueError(f"tombstone for {t.id} does not read back: {err or back}")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    atomic.atomic_write_text(path, text)
