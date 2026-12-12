#!/usr/bin/env python3
"""budget.py -- the prose-budget baseline: which over-budget fields are grandfathered.

`field_budget` was a WARNING and nothing else (store.py says why frontmatter
length costs anything at all), and on this repository 115 of them printed at
every commit, which is how a warning becomes wallpaper. The ratchet: a committed
baseline names every `<id> <field>` that was already over budget when the rule
arrived. Those stay warnings. A field NOT in the baseline is a blocking error,
and its message says "this commit introduced it" -- the author who just wrote it
is the one most likely to fix it. The file only shrinks by default
(`reg lint --write-baseline`); growing it takes `--accept-new`.

`field_budget: 0` disables the rule, and disabled has to mean SILENT. Every
caller here already returns empty on a zero budget, but that is only half of it:
a zero budget makes `over_budget` empty while the baseline is still on disk, so
whoever consumes the difference would report all 115 grandfathered entries as
`stale-baseline` and point the reader at `--write-baseline`, which would then
delete the grandfathering it took a decision to establish. Turning the budget
back on would make all 115 blocking errors. So the two consumers guard on the
budget BEFORE they read the baseline -- `lint()` emits nothing and
`--write-baseline` refuses -- and this note is here because that guard lives in
their code rather than in this module, where it would be easy to remove as dead.
"""
from __future__ import annotations

import os
import re
from dataclasses import dataclass

from . import atomic

__all__ = ["BASELINE_PATH", "Over", "load_baseline", "over_budget", "body_words",
           "body_over_budget", "format_baseline", "write_baseline"]

BASELINE_PATH = ".reg/budget-baseline"


@dataclass
class Over:
    rec: object          # record.Record
    field: str
    length: int
    budget: int

    @property
    def key(self) -> tuple[str, str]:
        return (self.rec.id, self.field)

    @property
    def overage(self) -> int:
        return self.length - self.budget


def load_baseline(root: str) -> set[tuple[str, str]]:
    """`<id> <field>` pairs; comments and blanks skipped; a malformed line is skipped too.

    Never raises: this runs inside `reg lint`, and a typo in the baseline must
    surface as "that field is new" (an error a human reads), not as a traceback.
    """
    path = os.path.join(root, BASELINE_PATH)
    out: set[tuple[str, str]] = set()
    try:
        with open(path, "r", encoding="utf-8") as fh:
            for line in fh:
                line = line.strip()
                if not line or line.startswith("#"):
                    continue
                parts = line.split()
                if len(parts) == 2:
                    out.add((parts[0], parts[1]))
    except OSError:
        return set()
    return out


def over_budget(store) -> list[Over]:
    """Every prose field over `field_budget`, in record order then field order."""
    budget = store.config.field_budget
    if not budget:
        return []
    out: list[Over] = []
    for rec in sorted(store.records, key=lambda r: r.path):
        for key in store.config.field_budget_fields:
            val = rec.meta.get(key)
            if isinstance(val, str) and len(val) > budget:
                out.append(Over(rec, key, len(val), budget))
    return out


_FENCE_RE = re.compile(r"^ {0,3}(`{3,}|~{3,})(.*)$")


def body_words(body: str) -> int:
    """Whitespace-separated words in `body`, outside fenced code blocks.

    Fenced code is excluded because it is quoted material -- a command, a config
    excerpt -- whose length says nothing about how much prose a reader wades
    through. Inline code counts: it sits in the sentence.
    """
    words, fence, held = 0, "", 0
    for line in body.splitlines():
        m = _FENCE_RE.match(line)
        if fence:
            # A closer is the opener's character, at least as long, and
            # nothing after it but space: ```` is not closed by ```, and
            # ```py opens a block, it never closes one.
            if m and m.group(1)[0] == fence[0] and len(m.group(1)) >= len(fence) \
                    and not m.group(2).strip():
                fence, held = "", 0
            else:
                held += len(line.split())
            continue
        if m and not (m.group(1)[0] == "`" and "`" in m.group(2)):
            fence = m.group(1)
            continue
        words += len(line.split())
    # A fence that never closes is not a code block a reader skips; counting
    # its words keeps an unclosed ``` from hiding the rest of the body.
    return words + held


def body_over_budget(store) -> list[Over]:
    """Every record body over `body_budget` words, as `Over(rec, "body", words, budget)`.

    A body that cannot be read is skipped here; lint reports it on its own.
    """
    budget = store.config.body_budget
    if not budget:
        return []
    from .record import BodyUnreadable
    out: list[Over] = []
    for rec in sorted(store.records, key=lambda r: r.path):
        try:
            n = body_words(rec.body)
        except BodyUnreadable:
            continue
        if n > budget:
            out.append(Over(rec, "body", n, budget))
    return out


def format_baseline(entries: set[tuple[str, str]]) -> str:
    lines = ["# reg budget baseline: what was over budget when the ratchet arrived.",
             "# `<id> <field>`: a header field over `field_budget` chars; listed ones WARN, any",
             "# other is an ERROR. `<id> body`: a body over `body_budget` words; only ever a WARN.",
             "# `reg lint --write-baseline` prunes; `--accept-new` is the only way to add."]
    lines += [f"{rid} {field}" for rid, field in sorted(entries)]
    return "\n".join(lines) + "\n"


def write_baseline(root: str, entries: set[tuple[str, str]]) -> None:
    full = os.path.join(root, BASELINE_PATH)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    atomic.atomic_write_text(full, format_baseline(entries))
