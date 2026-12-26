"""Drafts of the records a fallback-shaped site is missing (ADR-0525).

`reg scan` counts sites that carry no `@reg` marker. This turns each into the
`reg new` command that would record it, with everything a script can know
filled in -- the kind, the file, the enclosing function, the shipped pattern --
and the three things only the author knows left as placeholders: the title,
the reason and the falsifier. Nothing here writes a record. A drafted record
nobody judged is the registry filling with claims no one made.

Two callers share it: `reg suggest`, for code that already exists, and the
hook, for the lines an edit just added -- the one moment the author of the
fallback is certainly the reader.
"""
from __future__ import annotations

import os
import re
import shlex

from . import anchors
from . import langset as langset_mod

TITLE = "<what it falls back to, and when>"
REASON = "<why failing loudly here would be worse>"
REOPEN = "<what would make this fallback wrong>"

_PATTERN_RE = re.compile(r"\bsee pattern (P-\d{4})\b")


class Draft:
    """One function's unrecorded sites, and the command that records them."""

    __slots__ = ("path", "symbol", "sites", "covering", "comment")

    def __init__(self, path, symbol, sites, covering, comment):
        self.path, self.symbol, self.sites = path, symbol, sites
        self.covering, self.comment = covering, comment

    @property
    def lines(self):
        return [s.line_no for s in self.sites]

    @property
    def pattern(self):
        for site in self.sites:
            hit = _PATTERN_RE.search(site.gloss)
            if hit:
                return hit.group(1)
        return None

    def command(self) -> str:
        argv = ["reg", "new", "--kind", "fallback", "--affects", self.path]
        if self.symbol:
            argv += ["--symbol", f"{self.path}::{self.symbol}"]
        if self.pattern:
            argv += ["--pattern", self.pattern]
        argv += ["--disposition", "accepted", "--title", TITLE,
                 "--reason", REASON, "--reopen-when", REOPEN]
        return " ".join(shlex.quote(a) for a in argv)

    def marker(self) -> str:
        return f"{self.comment} @reg <its number>"

    def as_json(self) -> dict:
        return {
            "path": self.path, "symbol": self.symbol, "lines": self.lines,
            "sites": [{"line": s.line_no, "rule": s.rule_id, "gloss": s.gloss,
                       "text": s.text} for s in self.sites],
            "covering": self.covering, "pattern": self.pattern,
            "command": self.command(), "marker": self.marker(),
        }


def scannable(root: str, rel: str, config) -> "str | None":
    """The langset `rel` is scanned with, or None when no pass reads it."""
    if anchors.path_is_skipped(rel, config.skip_dirs):  # ADR-0102
        return None
    if anchors.is_scan_excluded(rel, config.scan_exclude):  # ADR-0255
        return None
    return langset_mod.langset_for_path(rel, root, config.langset, config.languages) or None


def drafts_for(root: str, rel: str, text: str, rules, langset: str, records,
               only_lines=None, tables=langset_mod.DEFAULTS) -> list:
    """Group the unmarked sites in ``text`` by enclosing function, one Draft
    each, in file order. ``only_lines`` keeps the sites whose line is in it.
    ``records`` are the live records on ``rel``: one naming the same function
    is listed as ``covering``, so the reader marks the line rather than writes
    a second record for a function that already has one.
    """
    sites = langset_mod.scan_text(text, rules, rel, langset=langset, tables=tables)
    if only_lines is not None:
        sites = [s for s in sites if s.line_no in only_lines]
    if not sites:
        return []
    owners = anchors.enclosing_symbols(os.path.join(root, rel),
                                       [s.line_no for s in sites]) or {}
    comment = (tables.comments.get(langset) or ("#",))[0]
    groups: dict = {}
    for site in sites:
        groups.setdefault(owners.get(site.line_no), []).append(site)
    out = []
    for symbol, group in sorted(groups.items(), key=lambda kv: kv[1][0].line_no):
        spec = f"{rel}::{symbol}" if symbol else None
        covering = [r.id for r in records
                    if r.kind_name == "fallback" and spec and spec in r.symbols]
        out.append(Draft(rel, symbol, group, covering, comment))
    return out


def hook_block(rel: str, drafts, limit: int = 3) -> str:
    """The block the hook adds after an edit that wrote unrecorded fallbacks."""
    n = sum(len(d.sites) for d in drafts)
    lines = [f"This edit added {n} fallback-shaped line(s) to {rel} that no record "
             f"or @reg marker covers:"]
    for d in drafts[:limit]:
        where = f"in {d.symbol}" if d.symbol else "at module level"
        for s in d.sites:
            lines.append(f"- line {s.line_no}, {where}: {s.rule_id} -- {s.gloss}")
        if d.covering:
            lines.append(f"  {', '.join(d.covering)} already names {d.symbol}; if it "
                         f"covers this, add `{d.comment} @reg <its number>` to the line.")
            lines.append(f"  Otherwise record it: {d.command()}")
        else:
            lines.append(f"  If it is deliberate, record why: {d.command()}")
        lines.append(f"  then add `{d.marker()}` to "
                     f"{'that line' if len(d.sites) == 1 else 'each of those lines'}.")
    if len(drafts) > limit:
        lines.append(f"  ...and {len(drafts) - limit} more function(s): reg suggest {rel}")
    lines.append("If one is not deliberate, make the code fail loudly instead.")
    return "\n".join(lines)


def hook_line(rel: str, drafts) -> str:
    """The over-budget form: existence, and where to read the rest."""
    n = sum(len(d.sites) for d in drafts)
    return (f"This edit added {n} fallback-shaped line(s) to {rel} that no record "
            f"or @reg marker covers; reg suggest {rel} drafts the records.")


def site_token(draft, site) -> str:
    """A session-dedup key for one site that survives lines moving."""
    import hashlib
    raw = f"{draft.symbol}|{site.rule_id}|{site.text}"
    return hashlib.sha1(raw.encode("utf-8")).hexdigest()[:12]
