#!/usr/bin/env python3
"""langset.py -- Class 2 heuristics: regexes that match fallback-shaped code.

Class 1 (structural, in lint.py) is zero-false-positive by construction and
blocks. Class 2 is the opposite and must never block.

Its false-positive rate is **irreducible, not untuned**. A `2>/dev/null` on a
liveness probe is correct. A `|| true` on a best-effort cleanup is correct. No
regex distinguishes those from the ones that hide a real failure, because the
difference is intent, which is not in the text.

That is why `reg scan` counts and exits 0. The first wrong block teaches a
suppression comment; suppression becomes reflex; the check then reports zero
forever and nobody notices it stopped working. A count that trends the wrong way
is weaker pressure than a gate, and it is the strongest pressure that does not
decay.
"""
from __future__ import annotations

import fnmatch
import os
import re
from types import MappingProxyType
from typing import Mapping, NamedTuple

from . import shipped
from .anchors import MARKER_RE

__all__ = ["Rule", "load_langset", "langset_for_path", "iter_code_lines",
           "scan_text", "Site", "langsets_dir", "overlay_dir", "apply_config",
           "EXT_LANGSET", "FILE_LANGSET", "LINE_COMMENT", "OVERLAY_SUBDIR"]

# Extension -> langset name. A file whose extension is not here is skipped
# rather than scanned with a guessed ruleset: applying Python heuristics to
# YAML would manufacture findings, and a manufactured finding in an advisory
# report is worse than a missed one -- it is what teaches people to ignore it.
EXT_LANGSET = MappingProxyType({
    ".py": "python", ".pyi": "python",
    ".sh": "shell", ".bash": "shell",
    ".js": "javascript", ".mjs": "javascript", ".cjs": "javascript",
    ".ts": "javascript", ".tsx": "javascript", ".jsx": "javascript",
    ".go": "go",
    ".rs": "rust",
})

# Basename glob -> langset, for files an extension cannot name: `Dockerfile`,
# `Makefile`, `Jenkinsfile`. Empty as shipped -- which ruleset a Dockerfile's
# RUN lines deserve is the repository's call -- and filled from `.reg/config`'s
# `langset_file` (TODO-0435). Consulted BEFORE the extension, so
# `Dockerfile.dev` can be named even though `.dev` means nothing.
FILE_LANGSET = MappingProxyType({})

# Interpreter -> langset for an extensionless file's shebang. Matched as a
# substring of the `#!` line, so `sh` also covers `bash`, `zsh` and `dash`;
# order decides, and a repository's own `langset_shebang` entries go FIRST.
_SHEBANG_LANGSET = (("python", "python"), ("bash", "shell"), ("sh", "shell"),
                    ("node", "javascript"))

# Line-comment openers per langset. A line that is ENTIRELY a comment is not a
# site -- and prose about a fallback is the commonest false positive there is,
# because the code most worth commenting is exactly the code these rules match.
# This repo's own fix for `or 0.0` was flagged as an instance of `or 0.0`.
#
# Deliberately only FULL-LINE comments, not trailing ones. Stripping from the
# first `#` would need to know about strings -- `2>/dev/null` and `${x:-#}` both
# contain one -- and mangling a real line to silence a rare false positive is the
# worse trade. A trailing comment still reports, and `@reg` retires it.
LINE_COMMENT = MappingProxyType({
    "python": ("#",),
    "shell": ("#",),
    "javascript": ("//", "*", "/*"),
    "go": ("//", "*", "/*"),
    "rust": ("//", "*", "/*"),
})


class LanguageTables(NamedTuple):
    extensions: Mapping[str, str]
    comments: Mapping[str, tuple[str, ...]]
    files: Mapping[str, str]
    shebangs: tuple[tuple[str, str], ...]


DEFAULTS = LanguageTables(EXT_LANGSET, LINE_COMMENT, FILE_LANGSET, _SHEBANG_LANGSET)


def apply_config(ext_map: dict, comment_map: dict, file_map: dict | None = None,
                 shebang_map: dict | None = None) -> LanguageTables:
    """Build a snapshot from shipped defaults for every configuration load."""
    if not (ext_map or comment_map or file_map or shebang_map):
        return DEFAULTS
    return LanguageTables(
        MappingProxyType({**EXT_LANGSET, **ext_map}),
        MappingProxyType({**LINE_COMMENT, **{k: tuple(v) for k, v in comment_map.items()}}),
        MappingProxyType({**FILE_LANGSET, **(file_map or {})}),
        (*((shebang_map or {}).items()), *_SHEBANG_LANGSET),
    )


class Rule:
    """One heuristic. `span` is how many consecutive CODE lines it reads.

    A regex that spells a newline -- the two characters `\\n` -- spans one
    line more per newline, because formatted code never puts `except E:` and
    `pass` on one line, so a single-line rule for that shape finds nothing in a
    real Python repository (TODO-0435). The lines are code lines as
    `iter_code_lines` yields them: blank lines, whole-line comments and `@reg`
    lines are not in the window, so a comment between a handler and its `pass` does
    not hide the site.
    """
    __slots__ = ("rule_id", "regex", "gloss", "span")

    def __init__(self, rule_id: str, regex: str, gloss: str) -> None:
        self.rule_id = rule_id
        self.gloss = gloss
        self.regex = re.compile(regex)
        self.span = regex.count("\\n") + 1


class Site:
    __slots__ = ("path", "line_no", "rule_id", "gloss", "text")

    def __init__(self, path, line_no, rule_id, gloss, text):
        self.path, self.line_no = path, line_no
        self.rule_id, self.gloss = rule_id, gloss
        self.text = text


def langsets_dir() -> str:
    """Where the .conf files live. Explicit-path-first, like every other
    resolver here: this runs under pre-commit and hooks, where PATH is not
    reliable. `REG_LANGSETS_DIR` exists so tests never read the shipped set."""
    env = os.environ.get("REG_LANGSETS_DIR")
    if env:
        return env
    return shipped.shipped_dir("langsets")


# Where a repository keeps its OWN rules, relative to the root. The shipped set
# is meant to be true everywhere, so a rule about one host's private install
# layout has no business in it -- it fires nowhere else and reads
# as noise, which is the one thing an advisory pass cannot afford.
OVERLAY_SUBDIR = os.path.join(".reg", "langsets")


def overlay_dir(root: str) -> str:
    """The repo-local langset directory for ``root``. Need not exist."""
    return os.path.join(root, OVERLAY_SUBDIR)


def _looks_like(path: str, tables: LanguageTables) -> str | None:
    try:
        with open(path, "r", encoding="utf-8") as fh:
            first = fh.readline(200)
    except (OSError, UnicodeDecodeError):
        return None
    if not first.startswith("#!"):
        return None
    for needle, name in tables.shebangs:
        if needle in first:
            return name
    return None


def langset_for_path(relpath: str, root: str = ".",
                     fallback: str | None = None,
                     tables: LanguageTables = DEFAULTS) -> str | None:
    """Which ruleset applies to ``relpath``, or None to leave it unscanned.

    ``fallback`` is `.reg/config`'s ``langset:``, and it answers exactly one
    question: what a file with NO extension and NO recognisable shebang is. Not
    a default for every unknown extension -- reading YAML with the Python rules
    would manufacture findings, and a manufactured finding in an advisory report
    is worse than a missed one, because it is what teaches people to ignore it.
    An extensionless file, by contrast, has no other evidence to go on, and a
    repository that says `langset: shell` has stated what its `bin/` holds.

    A shebang still wins. It is evidence read from the file itself, and a
    repo-wide setting is a statement about the files that carry none.
    """
    if tables.files:
        base = os.path.basename(relpath)
        for pattern, name in tables.files.items():
            if fnmatch.fnmatchcase(base, pattern):
                return name
    ext = os.path.splitext(relpath)[1].lower()
    if ext in tables.extensions:
        return tables.extensions[ext]
    if not ext:  # an extensionless executable is usually a shell script
        return _looks_like(os.path.join(root, relpath), tables) or fallback
    return None


def _parse_langset(path: str, name: str, *, required: bool) -> tuple[list[Rule], list[str]]:
    """One .conf file -> (rules, messages-about-skipped-lines).

    TAB-separated because a regex contains almost every other delimiter -- the
    same reasoning as the uninstall manifest, where a path may hold a colon.

    A malformed line is skipped, never guessed at -- the same rule `load_tools`
    follows, and now the same SHAPE. It used to return the rules alone, which
    made the skip silent: a rule whose regex no longer compiles, or one whose
    tabs were eaten by an editor, simply stopped matching, and the scan that
    reported nothing looked exactly like a scan that found nothing.

    `required` is what separates the shipped file from a repo's overlay. The
    shipped one being unreadable is every file of that language going unscanned
    with nothing said; an absent overlay is a repository that did not write one,
    which is the normal case and not news.
    """
    rules: list[Rule] = []
    errors: list[str] = []
    try:
        with open(path, "r", encoding="utf-8") as fh:
            for line_no, line in enumerate(fh, 1):
                line = line.rstrip("\n")
                if not line.strip() or line.lstrip().startswith("#"):
                    continue
                parts = line.split("\t")
                if len(parts) < 3:
                    errors.append(f"{path}:{line_no}: expected three TAB-separated "
                                  f"fields (id, regex, gloss); line skipped")
                    continue
                rule_id, regex, gloss = parts[0].strip(), parts[1], "\t".join(parts[2:]).strip()
                if not rule_id or not regex:
                    errors.append(f"{path}:{line_no}: rule id and regex are both "
                                  f"required; line skipped")
                    continue
                try:
                    rules.append(Rule(rule_id, regex, gloss))
                except re.error as exc:
                    errors.append(f"{path}:{line_no}: rule {rule_id!r} does not "
                                  f"compile ({exc}); line skipped")
    except OSError as exc:
        if not required:
            return [], []
        # Absent counts as unreadable here, unlike `.reg/tools` where an absent
        # manifest means "this project declares no tools". A langset is asked
        # for BY NAME, derived from a file this scan is about to read, so a
        # missing one is not a choice anybody made.
        return [], [f"{path}: cannot read langset ({exc}); no file using "
                    f"the {name} ruleset will be scanned"]
    return rules, errors


def load_langset(name: str, directory: str | None = None,
                 root: str | None = None) -> tuple[list[Rule], list[str]]:
    """The shipped ruleset for ``name``, with ``root``'s overlay applied.

    TWO LAYERS, and the split is by who the rule is true for. The shipped set
    under `langsets/` claims to hold everywhere `reg` runs; `<root>/.reg/
    langsets/<name>.conf` holds this repository's own. A rule id present in both
    is REPLACED by the overlay -- so a project can tighten or soften a shipped
    rule without forking the file -- and an id only in the overlay is appended.
    A name that ships nothing but has a repo-local file is a langset the
    repository owns.

    The shipped set is where the rule came from, so the order it defines is
    kept: an overlaid id stays where it was rather than jumping to the end. It
    matters only for reading, and reading is the whole point of an advisory
    report.

    The overlay exists because the shipped `shell.conf` carried
    `rustup-proxy-direct`, a rule about one host's private `cargo/bin`
    layout. In any other checkout it can only be
    noise, and noise in a pass nobody is obliged to act on is how the pass stops
    being read. `root=None` skips the overlay entirely, which is what a caller
    that has no repository (a unit test with an explicit `directory`) wants.

    Returns (rules, messages-about-skipped-lines); `reg scan` prints the
    messages on stderr and does not change its exit code, because a broken
    ruleset is a fact about the checkout rather than a finding about the code.
    """
    directory = directory or langsets_dir()
    over, over_errors = ([], [])
    if root is not None:
        over, over_errors = _parse_langset(
            os.path.join(overlay_dir(root), f"{name}.conf"), name, required=False)
    # The shipped file is REQUIRED only when the repository has no rules of its
    # own for this name: `.reg/langsets/go.conf` with no shipped go.conf is a
    # langset the repository wrote, not one that went missing.
    rules, errors = _parse_langset(os.path.join(directory, f"{name}.conf"),
                                   name, required=not over)
    if root is None:
        return rules, errors
    errors.extend(over_errors)

    index = {rule.rule_id: i for i, rule in enumerate(rules)}
    for rule in over:
        if rule.rule_id in index:
            rules[index[rule.rule_id]] = rule
        else:
            index[rule.rule_id] = len(rules)
            rules.append(rule)
    return rules, errors


def iter_code_lines(text: str, langset: str | None = None, tables: LanguageTables = DEFAULTS):
    """Yield ``(line_no, line)`` for the lines a pass has any business reading.

    THE one place the three skips live. They were written three times -- here,
    and in tools.py's `extract_invocations` and `discover` -- and the copies had
    already drifted: two of them tested `line.lstrip().startswith("#")` and the
    third tested nothing, so a langset knew about `//` while a tool pass did
    not, and a commented-out invocation in a `.js` file reported as real.

    Three skips, and each is a different argument:

    * **Blank lines.** Nothing to say about them, and skipping them here means
      no caller has to.

    * **Whole-line comments, per LINE_COMMENT[langset].** Commented-out code is
      the one place a stale flag or a bare fallback is CORRECT -- it is a note
      about what used to work -- and no pass here has business arguing with it.
      Only FULL-LINE comments; see LINE_COMMENT for why a trailing one is left
      alone. An unknown langset contributes no openers, so it skips none: a
      guessed comment syntax silences real lines, which is the expensive
      direction for a check that is only worth having if it is trusted.

    * **A line carrying an `@reg` marker.** It has been looked at, and
      continuing to report it is how a report becomes background noise. That
      marker is the suppression mechanism for every pass, and it is a *good*
      one because suppressing costs exactly as much as recording.

      MARKER_RE, not the substring `@reg`. The substring test is what a
      decorated Python definition trips over: `@register(default=y or 0)`
      contains `@reg`, carries a genuine `or 0`, and was silently exempt from
      every pass. A marker is `@reg` followed by an ID, so requiring the ID
      costs a real marker nothing and stops a coincidence suppressing a site.
    """
    openers = tables.comments.get(langset or "", ())
    for line_no, line in enumerate(text.splitlines(), 1):
        stripped = line.lstrip()
        if not stripped:
            continue
        if openers and stripped.startswith(openers):
            continue
        if MARKER_RE.search(line):
            continue
        yield line_no, line


def scan_text(text: str, rules, path: str = "", langset: str | None = None,
              tables: LanguageTables = DEFAULTS) -> list[Site]:
    """Report one site per (line, rule). Skips are `iter_code_lines`'.

    A multi-line rule reads the window of code lines starting at each line, and
    the match must START on that first line: otherwise the window beginning one
    line earlier matches the same text and the site is reported twice, once on
    a line that has nothing to do with it.
    """
    sites: list[Site] = []
    lines = list(iter_code_lines(text, langset, tables))
    for i, (line_no, line) in enumerate(lines):
        for rule in rules:
            if rule.span == 1:
                hit = rule.regex.search(line)
            else:
                window = "\n".join(code for _, code in lines[i:i + rule.span])
                hit = rule.regex.search(window)
                if hit and hit.start() > len(line):
                    hit = None
            if hit:
                sites.append(Site(path, line_no, rule.rule_id, rule.gloss, line.strip()[:120]))
    return sites
