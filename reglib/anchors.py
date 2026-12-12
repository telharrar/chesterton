#!/usr/bin/env python3
"""anchors.py -- how a record binds to code, in both directions.

Three anchor forms, and the choice among them is evidence-driven:

* ``affects:`` globs -- REQUIRED, at least one. The only form that works for a
  file that does not exist yet, and the only one that can describe an ABSENCE
  ("the diagnostic is that this directory is missing", "an empty artifact was
  written for downstream compatibility"). You cannot put a marker in a file that
  is not there.

* ``symbols:`` -- optional, ``path::name``, resolved by AST for Python so a
  rename fails loudly instead of rotting quietly.

* ``@reg <id>`` markers in code -- optional but encouraged, and matched by a bare
  token regex so comment syntax is irrelevant and the mechanism is
  language-agnostic. Optional because REQUIRING them would mean touching code to
  record a finding, and the cost of recording must stay at zero.

``file:line`` is deliberately unsupported. A sibling project measured its own
corpus and found 31 of 57 line-citations -- 54 % -- pointing at something other
than what the prose claimed. That form does not degrade gracefully; it degrades
to majority-wrong.

The linter checks BOTH directions: a glob matching no extant path is an error,
and a marker naming no extant record is an error. One direction alone leaves the
half that actually bit us unguarded.
"""
from __future__ import annotations

import functools
import os
import re

from . import record as record_mod

__all__ = [
    "canonical", "repo_rel",
    "glob_to_regex", "match_glob", "record_matches_path", "norm_rel",
    "iter_repo_files", "is_scannable", "scan_markers", "MARKER_RE",
    "resolve_symbol", "SKIP_DIRS", "effective_skip_dirs",
    "skipped_dir_in_path", "path_is_skipped", "ANCHORABLE_IN_SKIPPED",
    "is_scan_excluded", "TOOLS_PATH", "HELP_ROOT", "tools_manifest_exists",
]

# A marker is the bare number or the prefixed form. Both resolve, because the
# number is the identity -- so a re-kind does not invalidate markers already in
# the tree, and a stale prefix is a warning the linter can auto-fix.
#
# Built from `record`'s id grammar rather than a fourth hand-written copy of it.
# `record` imports nothing but the standard library, deliberately, so this stays
# acyclic: anchors -> record, and never back.
MARKER_RE = re.compile(
    r"@reg\s+((?:%s-)?%s)\b" % (record_mod.ID_PREFIX, record_mod.ID_NUMBER))

# Two paths the tool subsystem owns, defined HERE rather than in `tools.py`.
# Both are read by modules that must keep working on a repo declaring no tools
# at all -- `store` excludes the capture tree from every scan, `lint` and `reg`
# name the manifest -- and a constant is not worth importing a 1500-line
# subsystem for. `tools.py` re-exports both, so nothing that already says
# `tools.TOOLS_PATH` had to change. This file imports `record` and nothing else
# in the package, and must stay that way: `tools` imports it, so an import back
# would close the cycle.
#
# The manifest, beside the config: declaring external tools is opt-in per
# project, and its ABSENCE is the common case this indirection exists for.
TOOLS_PATH = os.path.join(".reg", "tools")

# Where a capture lands: docs/help/<tool>/<version>/. Under docs/ rather than
# .reg/ because the files are for a reader -- human or agent -- and the tree is
# the index: `ls docs/help/jq` answers "which versions has this repo seen".
HELP_ROOT = "docs/help"


def tools_manifest_exists(root: str) -> bool:
    """Whether this repository declares any external tools.

    The one spelling of the test. It had four -- `store.load`, `lint`, and two
    sites in `reg.py` -- each an inline `os.path.exists(os.path.join(root,
    anchors.TOOLS_PATH))`, and each of them decides whether the 1500-line tool
    subsystem is imported at all. Four copies of a predicate that gates an
    import is four places for the answer to diverge, and the divergence is
    invisible: a copy left behind still returns True on a repo with a manifest,
    so nothing fails until the day one of them is meant to say no.

    PURE FILESYSTEM. It answers "is there a manifest", never "should the
    subsystem run" -- that question also consults `tools: off` in the config and
    lives in `store.tools_enabled`, which has a Config to read. Keeping the two
    apart is what lets `reg tool add` refuse under `tools: off` on a repo that
    has no manifest yet, where this predicate is False for an unrelated reason.
    """
    return os.path.exists(os.path.join(root, TOOLS_PATH))


SKIP_DIRS = {
    ".git", ".hg", ".svn", "node_modules", "__pycache__", ".mypy_cache",
    ".pytest_cache", ".ruff_cache", ".venv", "venv", ".tox", ".idea",
    "dist", "build", ".eggs", ".reg",
}

# Paths inside a skipped directory that a record may nonetheless ANCHOR to.
# Scanning and anchoring are different questions, and `.reg` is the one place
# they diverge: nothing in it is source a Class 2 heuristic should read, and two
# of its files are configuration whose settings are exactly the kind of thing a
# decision is made about. `norm_rel`'s docstring has promised `.reg/config` was
# reachable since the day it was written; it was not, and the refusal
# ("excluded-anchor") is a blocking lint error, so the argument for a setting
# could only be recorded somewhere that does not govern it.
#
# Both entries are FILES, and nothing nests under either one today: `tool
# capture` writes its vendored help text under the help tree, not beneath
# `.reg/tools`. The match is a prefix anyway -- insurance, so that a future
# layout putting anything under one of these names inherits the exemption
# instead of hitting a blocking `excluded-anchor` that reads as a bug in the
# linter. Equality would be correct for the tuple as it stands; it would also
# be silently wrong the day that changes.
#
# Exactly these two, and the built-in skip list is NOT otherwise overridable: a
# repo adds names with `skip_dirs`, and nothing subtracts. An escape hatch per
# directory would make "is this path inspected" a question with a different
# answer in every checkout.
ANCHORABLE_IN_SKIPPED = (".reg/config", ".reg/tools")

_MAX_SCAN_BYTES = 2 * 1024 * 1024

# Extensions no inspection pass can read as text. Fixed and deliberately short:
# every entry is a container or a compiled artefact whose bytes are not UTF-8,
# so the only outcome of opening one is the UnicodeDecodeError branch. It is a
# speed filter, not a policy -- `is_scannable` decides what gets READ, and a
# record may still ANCHOR to any of these (the existence listing is unfiltered,
# ADR-0250). Adding a source extension here would silence real `@reg` markers,
# which is the one direction that fails without a symptom.
_BINARY_EXTS = frozenset((
    ".png", ".jpg", ".gif", ".pdf", ".zip", ".gz", ".xz", ".tar", ".bin",
    ".pyc", ".so", ".whl", ".gguf", ".safetensors", ".pth",
))


@functools.lru_cache(maxsize=4096)
def glob_to_regex(pattern: str) -> re.Pattern:
    """Translate a path glob to a regex.

    Memoised because the callers are quadratic by nature: `lint` asks every
    record's globs about every file in the tree, which on a 74-record repo is
    ~220k calls for a few hundred distinct patterns. Uncached, that compilation
    was 85% of `reg lint`'s runtime -- 4.3s, enough to make it too slow to put
    in pre-commit, which is the one place it has to run.

    Segment-aware on purpose, unlike ``fnmatch``: ``*`` stops at ``/`` and ``**``
    is what crosses directories. ``fnmatch``'s ``*`` swallows separators, so
    ``src/*.py`` would match ``src/io/loaders.py`` and a record scoped to one
    directory would silently fire for the whole subtree.
    """
    i, n, out = 0, len(pattern), ["(?s:"]
    while i < n:
        ch = pattern[i]
        if ch == "*":
            if pattern[i:i + 3] == "**/":
                out.append(r"(?:.*/)?")
                i += 3
                continue
            if pattern[i:i + 2] == "**":
                out.append(r".*")
                i += 2
                continue
            out.append(r"[^/]*")
            i += 1
        elif ch == "?":
            out.append(r"[^/]")
            i += 1
        elif ch == "[":
            j = i + 1
            if j < n and pattern[j] in "!^":
                j += 1
            if j < n and pattern[j] == "]":
                j += 1
            while j < n and pattern[j] != "]":
                j += 1
            if j >= n:
                out.append(re.escape(ch))
                i += 1
            else:
                # A `[` inside a class is literal in a glob and a nested set to
                # `re`, which warns on stderr: `[[]` is how an anchor spells a
                # literal `app/[id]/`, and the hook must stay silent there. A
                # negated class never matches `/`, or `src/a[!x]c.py` would
                # match `src/a/c.py` across a segment.
                inner = pattern[i + 1:j].replace("\\", r"\\").replace("[", r"\[")
                if inner and inner[0] in "!^":
                    inner = "^/" + inner[1:]
                out.append(f"[{inner}]")
                i = j + 1
        else:
            out.append(re.escape(ch))
            i += 1
    out.append(r")\Z")
    return re.compile("".join(out))


def canonical(path: str) -> str:
    """The physical absolute path: ``realpath``, never ``abspath``.

    ``abspath`` resolves ``..`` textually and leaves symlinks in place, so two
    spellings of one file compare unequal -- and `reg` compares paths on both
    of its halves. `--root /work/linkA` was kept as written while Python reads
    the cwd back PHYSICALLY, so `relpath` produced `../repoA/src/m.py`, which
    matches no glob: `query --file` printed "no records" for a file the
    registry governs. The hook had the same fault from the other side, and
    failed more quietly still -- a PostToolUse `file_path` through a symlinked
    checkout landed in the OUTSIDE bucket, which contributes no block at all,
    so the hook simply said nothing.

    Both are confident wrong answers rather than errors, which is why this is a
    one-liner with a long comment: the call is trivial and the reason it must
    be `realpath` on EVERY side of a comparison is not. Canonicalising one side
    only reintroduces the bug with the sign flipped.

    TOTAL BY DESIGN -- and the `except` is the load-bearing half, not a
    defensive habit. `abspath` is pure string arithmetic and cannot fail;
    `realpath` calls `lstat`, so it RAISES on a name the kernel will not accept:
    ValueError for an embedded NUL, UnicodeEncodeError (a ValueError subclass)
    for a lone surrogate. Those names arrive in `reg hook`'s payload, where the
    caller is a JSON document rather than argv -- and the raise escapes to
    `cmd_hook`'s outer handler, which returns silently -- so no record block is
    built at all, for any path in the payload, including the good ones.
    (`_hook_paths` runs at the TOP of that `try` -- only the config load
    precedes it -- so nothing has been built when it runs: the loss is the
    whole response, not a partial one. The
    "discards the blocks already built" reading is ADR-0114's, where it is
    true; it was borrowed here and is not.)
    A path the kernel cannot name has no physical form to resolve to,
    so the textual normalisation is the whole of the right answer for it; it
    then fails later, per file, where one bad path costs one file.
    Pinned by tests/test_reg_tools_scan.sh, "the hook survives a path it
    cannot open". Do not simplify this back to a bare `realpath`.
    """
    try:
        return os.path.realpath(path)
    except (ValueError, OSError):
        return os.path.abspath(path)


def norm_rel(path: str) -> str:
    """Normalise a repo-relative path: separators to '/', leading './' removed.

    NOT `lstrip("./")`. lstrip takes a character SET, so it eats every leading
    '.' and '/' -- turning '.github/workflows/ci.yml' into
    'github/workflows/ci.yml' and '.reg/config' into 'reg/config'. Every
    dotfile-rooted path was therefore unmatchable by any glob, silently: the
    record looked fine, the file existed, and retrieval simply returned nothing.
    """
    path = path.strip().replace(os.sep, "/")
    while path.startswith("./"):
        path = path[2:]
    return path


def repo_rel(root: str, given: str) -> str | None:
    """A path as the caller typed it -> repo-relative, or None if it is outside.

    ONE resolver, because there were three and they disagreed. `query --file`
    abspath'd first, so it meant the cwd; `_resolve_inspect_paths` treated any
    non-absolute argument as ROOT-relative; `_hook_paths` joined root and
    candidate and relpath'd back. Same question, three answers -- and the
    middle one is why `cd sub && reg scan a.sh` reported "no fallback-shaped
    sites in 0 scanned file(s)": `a.sh` was read as `<root>/a.sh`, which does
    not exist, so the file was dropped and the run reported CLEAN over nothing.
    An advisory pass that reports clean because it never opened the file is
    worse than no pass at all.

    CWD-RELATIVE, like every other CLI. `main()` chdirs to the root only when
    `--root` was given, so with the flag the two readings coincide by
    construction, and without it a relative argument means what the shell
    means. Both sides are canonicalised for the reason `canonical` exists: a
    symlinked spelling on either half compares unequal and produces a `../`
    that matches no glob.

    A caller whose paths are NOT shell arguments joins the root itself before
    calling -- `_hook_paths` does, because a relative `file_path` in a JSON
    payload means the session root and the cwd of a hook process is whatever
    directory the session happens to be standing in.

    Returns None for a path outside the tree rather than that `../` string,
    so the caller has to decide what to say instead of silently asking a
    question no glob can answer. The test is `..` or `../`, not
    `startswith("..")`: a file genuinely named `..hidden` at the root is inside.
    `canonical` is total (FLBK-0249), so this is too.
    """
    absolute = canonical(
        given if os.path.isabs(given) else os.path.join(os.getcwd(), given))
    rel = norm_rel(os.path.relpath(absolute, canonical(root)))
    if rel == ".." or rel.startswith("../"):
        return None
    return rel


def match_glob(pattern: str, relpath: str) -> bool:
    return bool(glob_to_regex(pattern.strip()).match(norm_rel(relpath)))


def record_matches_path(globs, relpath: str) -> bool:
    return any(match_glob(g, relpath) for g in globs if g.strip())


def is_scan_excluded(rel: str, excludes) -> bool:
    """True if `.reg/config`'s ``scan_exclude`` says ``rel`` is not code.

    The same matcher as an `affects` glob, so a path is spelled one way in
    both lists. This is a READING filter like `is_scannable`, not an
    inspection boundary like `skip_dirs`: an excluded file still exists to
    `dangling-glob`, may be anchored, and is still read for `@reg` markers.
    """
    return record_matches_path(excludes, rel)


def effective_skip_dirs(extra_skip_dirs=None) -> set[str]:
    """Built-in junk directories plus exact per-repository additions."""
    return SKIP_DIRS | {str(d).strip() for d in (extra_skip_dirs or ()) if str(d).strip()}


def _is_anchorable_exception(rel: str) -> bool:
    """Whether ``rel`` -- a path OR an affects glob -- may anchor inside `.reg`.

    A literal is a prefix test. A pattern is admitted when it matches one of
    the exempt files: `.reg/*` covers both settings files and is a correct
    anchor for a record about `.reg` as a whole, and refusing it would send
    the author to write two literals for one decision. A pattern that matches
    none of them (`.reg/langsets/*`) is still refused, exactly as the literal
    would be. The existence listing knows the same two files, so a pattern
    admitted here is not then reported as dangling -- see `iter_repo_files`.
    """
    if any(ch in rel for ch in "*?["):
        rx = glob_to_regex(rel)
        return any(rx.match(allowed) for allowed in ANCHORABLE_IN_SKIPPED)
    return any(rel == allowed or rel.startswith(allowed + "/")
               for allowed in ANCHORABLE_IN_SKIPPED)


def skipped_dir_in_path(path: str, extra_skip_dirs=None, *,
                        include_leaf: bool = False,
                        for_anchor: bool = False) -> str | None:
    """Return the first excluded directory component in a repo-relative path.

    Components are exact. In particular, excluding ``.git`` must not exclude
    ``.github`` -- that prefix bug once made real workflow anchors disappear.
    The leaf is a filename by default; callers checking a directory can opt in.

    ``for_anchor`` says WHICH QUESTION is being asked, and it has no default
    that covers both: "should this file be read by a scan" and "may a record
    point at it" are different, and the second admits `ANCHORABLE_IN_SKIPPED`.
    Only the four anchoring sites pass it -- the linter's two anchor checks,
    the prose-token scan that proposes anchors, and `Store.for_path`, which is
    retrieval. Every inspection path (`_inspect_targets`, the hook's tools
    block) leaves it False, so `.reg` stays unscanned.
    """
    rel = norm_rel(path)
    if for_anchor and _is_anchorable_exception(rel):
        return None
    parts = [p for p in rel.split("/") if p not in ("", ".")]
    candidates = parts if include_leaf else parts[:-1]
    skipped = effective_skip_dirs(extra_skip_dirs)
    return next((part for part in candidates if part in skipped), None)


def path_is_skipped(path: str, extra_skip_dirs=None, *,
                    include_leaf: bool = False, for_anchor: bool = False) -> bool:
    return skipped_dir_in_path(path, extra_skip_dirs, include_leaf=include_leaf,
                               for_anchor=for_anchor) is not None


def is_scannable(root: str, rel: str) -> bool:
    """True if ``rel`` is a file an inspection pass should OPEN and read.

    The reading filters, in one predicate, so a caller that already holds the
    full listing can derive the scan subset from it instead of walking twice --
    which is what `lint` does, and the walk is the expensive half.

    Four exclusions, each about reading rather than about existing:

    * A file whose extension is in `_BINARY_EXTS`. Not valid UTF-8 by
      construction, so `scan_markers` opens it, reads until the decode fails and
      throws the bytes away -- 3.8 MB of PNG on this tree, decoded for nothing.
      An EXTENSION rather than a sniff: this is a listing filter, and stat'ing
      or reading a header off every file to answer it would cost more than the
      reads it saves. A binary with a source extension is still read and still
      handled, by the UnicodeDecodeError branch that has always been there.

    * atomic.py writes `.<basename>.<rand>.tmp` NEXT TO its target, so a
      SIGKILL mid-`reg new` leaves one in a record directory. Store.load never
      reads it (it globs `*.md`), but the walk has no extension filter and
      `marker_exclude` does not cover `.tmp` -- so the dead record's body would
      be scanned, and the `@reg` marker in it would make `reg lint`, the
      BLOCKING gate, report a marker naming no record. Nothing legitimate is
      lost: a `.tmp` is by construction a half-written file nobody anchors to.
    * A symlink is a second name for bytes that are usually in this listing
      already under their own path, so reading it reports every marker in the
      target twice -- once at a path nobody edits -- or, when it points out of
      the tree, reads a file this repository does not contain.
    * A file over `_MAX_SCAN_BYTES` is data rather than source, and reading it
      line by line is what makes an inspection pass slow enough to matter in
      pre-commit, which is the one place it has to run.
    """
    if rel.endswith(".tmp"):
        return False
    if os.path.splitext(rel)[1].lower() in _BINARY_EXTS:
        return False
    full = os.path.join(root, rel)
    try:
        return not os.path.islink(full) and os.path.getsize(full) <= _MAX_SCAN_BYTES
    except OSError:
        return False


def iter_repo_files(root: str, extra_skip_dirs=None, *, for_scan: bool):
    """Yield repo-relative paths under ``root``, pruning the skipped trees.

    `for_scan` says WHICH QUESTION is being asked, and it has no default
    because the two answers differ and the wrong one is silent:

    * ``for_scan=False`` -- does this path EXIST. Every name the walk sees:
      symlinks to files, files of any size, atomic `.tmp` leftovers.
    * ``for_scan=True`` -- should this file be READ. Today's listing, filtered
      by `is_scannable`.

    They were one listing, built for scanning, and `lint` answered the
    existence question with it. `dangling-glob` is an ERROR rule, so that is
    the BLOCKING commit gate saying a file is not there while it is -- for a
    record anchored to a symlink (this repo's own `CLAUDE.md` is one) or to
    anything over 2 MiB. The finding names the anchor, not the filter, so the
    obvious repair is to delete a correct anchor; there is no way to tell that
    outcome from an anchor to a genuinely deleted file.
    """
    skipped = effective_skip_dirs(extra_skip_dirs)
    for dirpath, dirnames, filenames in os.walk(root):
        # Match SKIP_DIRS exactly -- NOT by ".git" prefix. `.git` is already in
        # the set, and the prefix test additionally swallowed `.github` (and
        # would swallow `.gitlab`), which hold real, anchorable files. The
        # symptom was silent and one-directional: a record anchored to
        # `.github/workflows/*.yml` reported `dangling-glob` as though the
        # workflow did not exist, and no `@reg` marker there was ever scanned.
        dirnames[:] = sorted(d for d in dirnames if d not in skipped)
        for name in sorted(filenames):
            rel = os.path.relpath(os.path.join(dirpath, name), root)
            if for_scan and not is_scannable(root, rel):
                continue
            yield rel
    # The EXISTENCE listing also knows the two files `.reg` is pruned around.
    # They are anchorable (ANCHORABLE_IN_SKIPPED), and `dangling-glob` answers
    # a pattern from this listing -- so without them `.reg/*` cleared
    # `excluded-anchor` and then died as dangling: an anchor right by one rule
    # and impossible by the next. Never for a scan: nothing in `.reg` is read.
    if not for_scan:
        for allowed in ANCHORABLE_IN_SKIPPED:
            if os.path.isfile(os.path.join(root, allowed)):
                yield allowed


def scan_markers(root: str, paths=None):
    """Find every ``@reg <id>`` marker in the tree.

    Returns [(relpath, line_no, token)]. Files that are not valid UTF-8 are
    skipped rather than guessed at -- a binary that happens to contain the byte
    sequence is not a marker.
    """
    found = []
    candidates = paths if paths is not None else iter_repo_files(root, for_scan=True)
    for rel in candidates:
        full = os.path.join(root, rel)
        try:
            with open(full, "r", encoding="utf-8") as fh:
                for line_no, line in enumerate(fh, 1):
                    for m in MARKER_RE.finditer(line):
                        found.append((rel, line_no, m.group(1)))
        except (OSError, UnicodeDecodeError):
            continue
    return found


#: Returned by `_python_tree` for a file it would not hand the parser.
TOO_DEEP = "too-deep"

#: Operator characters above which a Python before 3.12 is not handed the file.
#: ast.parse there has no C-stack guard: a 180,000-deep `1+1+...` SEGFAULTS
#: the interpreter (measured on 3.8 and 3.10), which no except can catch, and
#: the hook dies with every record it would have delivered. Nesting depth is
#: bounded by the operators that build it, so this count bounds the depth;
#: reg.py, the largest file here, has about 13,000. 3.12 raises
#: RecursionError instead, which the callers catch.
_PRE_312_OPERATOR_CAP = 50_000
_OPERATOR_CHARS = "+-*/%@&|^~.([<>"


def _python_tree(full_path: str):
    """The module's AST; None when it cannot be read or parsed; TOO_DEEP when
    this interpreter could crash parsing it (see _PRE_312_OPERATOR_CAP)."""
    # Function-scope on purpose: `ast` costs ~2 ms to import and is reached
    # only by a `path::symbol` anchor, while every `reg` invocation -- the
    # Claude hook on every edit, the pre-commit gate -- imports this module.
    # Hoisting it to the top is the tidying that silently gives that back.
    import ast
    import sys

    try:
        with open(full_path, "r", encoding="utf-8") as fh:
            text = fh.read()
    except (OSError, UnicodeDecodeError, ValueError):  # @reg 0524
        return None
    if sys.version_info < (3, 12) and (
            sum(text.count(c) for c in _OPERATOR_CHARS) + text.count("not ")
            > _PRE_312_OPERATOR_CAP):  # @reg 0526
        return TOO_DEEP
    try:
        return ast.parse(text, filename=full_path)
    except (SyntaxError, ValueError):  # @reg 0524
        return None
    # What 3.12+ raises where the guard above answers for older ones, so the
    # two give one answer; uncaught, it would cost the hook every record on
    # the file rather than only the narrowing.
    except (RecursionError, MemoryError):  # @reg 0524
        return TOO_DEEP


def _tree_defines(tree, symbol: str) -> bool:
    """True if ``symbol`` (``name`` or ``Class.method``) is defined in the module."""
    import ast  # function-scope: see _python_tree

    wanted = symbol.split(".")

    def walk(nodes, remaining) -> bool:
        head, rest = remaining[0], remaining[1:]
        for node in nodes:
            name = getattr(node, "name", None)
            if name != head:
                continue
            if not rest:
                return True
            if walk(getattr(node, "body", []), rest):
                return True
        return False

    defs = [n for n in ast.walk(tree)
            if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef))]
    if len(wanted) == 1:
        return any(d.name == wanted[0] for d in defs)
    return walk(tree.body, wanted)


# Every shape bash accepts for a function definition, and the omission was not
# academic: `function name {` is the ksh-style form with no parentheses at all,
# so a record anchored to one reported `bad-symbol` -- an ERROR -- for a
# function sitting in the file. Two alternatives, because the parentheses and
# the keyword are independently optional and only one of them may be absent:
#
#   function name {      keyword form; a brace is what ends it
#   name()               parenthesis form
#   function name()      both, which the second alternative already covered
#
# The brace form deliberately requires the `{`. Without it `function` followed
# by the name is any line that MENTIONS the word, and a bare `{name}` alone
# would match every call site.
_SH_DEF_TMPL = (
    r"(?:^|\s)(?:"
    r"function\s+{name}\s*\{{"
    r"|"
    r"(?:function\s+)?{name}\s*\(\s*\)"
    r")"
)


# Any shell function definition, for where the previous one ends. The same two
# shapes as _SH_DEF_TMPL, with the name left open.
_SH_ANY_DEF = re.compile(_SH_DEF_TMPL.format(name=r"[A-Za-z_][A-Za-z0-9_:.-]*"))


def symbol_ranges(full_path: str, names) -> "dict[str, list[tuple[int, int]]] | None":
    """The 1-based, inclusive line ranges each of ``names`` spans, for the hook's
    narrowing (ADR-0524). ``None`` when the file's language has no resolver or
    the file cannot be read or parsed: the caller then delivers the whole file.
    A name absent from the result is not defined in the file.

    Python by AST: a function or class from its first decorator to
    ``end_lineno``; a bare name matches its definition at any depth, a dotted
    one walks from the module. Shell from the definition line to the line
    before the next definition, which errs wide -- the side that delivers.
    """
    if full_path.endswith(".py"):
        return _python_symbol_ranges(full_path, names)
    if full_path.endswith((".sh", ".bash")) or _looks_like_shell(full_path):
        return _shell_symbol_ranges(full_path, names)
    return None


def _python_symbol_ranges(full_path: str, names):
    import ast  # function-scope: see _python_tree

    tree = _python_tree(full_path)
    if tree is None or tree is TOO_DEEP:
        return None
    kinds = (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)

    def span(node):
        start = min([node.lineno] + [d.lineno for d in node.decorator_list])
        return (start, getattr(node, "end_lineno", None) or node.lineno)

    out: dict = {}
    for name in names:
        parts = name.split(".")
        if len(parts) == 1:
            found = [span(n) for n in ast.walk(tree) if isinstance(n, kinds) and n.name == name]
        else:
            level = [tree]
            for part in parts:
                level = [n for parent in level for n in getattr(parent, "body", [])
                         if isinstance(n, kinds) and n.name == part]
            found = [span(n) for n in level]
        if found:
            out[name] = found
    return out


def _shell_symbol_ranges(full_path: str, names):
    try:
        with open(full_path, "r", encoding="utf-8") as fh:
            lines = fh.read().split("\n")
    except (OSError, UnicodeDecodeError):  # @reg 0524
        return None
    # Full-line comments skipped, as resolve_symbol does.
    starts = [i for i, line in enumerate(lines, 1)
              if not line.lstrip().startswith("#") and _SH_ANY_DEF.search(line)]
    out: dict = {}
    for name in names:
        pat = re.compile(_SH_DEF_TMPL.format(name=re.escape(name)))
        found = []
        for start in starts:
            if pat.search(lines[start - 1]):
                later = [s for s in starts if s > start]
                found.append((start, (later[0] - 1) if later else len(lines)))
        if found:
            out[name] = found
    return out


def enclosing_symbols(full_path: str, line_nos) -> "dict[int, str | None] | None":
    """The innermost function or class around each of ``line_nos``, spelled the
    way a ``path::symbol`` anchor names it (``Cache.get``), or None for a line
    outside every definition. ``None`` as a whole when the language has no
    resolver or the file cannot be read or parsed -- the inverse of
    `symbol_ranges`, and the drafts in `reglib/suggest.py` then name no symbol.
    """
    if full_path.endswith(".py"):
        return _python_enclosing(full_path, line_nos)
    if full_path.endswith((".sh", ".bash")) or _looks_like_shell(full_path):
        return _shell_enclosing(full_path, line_nos)
    return None


def _python_enclosing(full_path: str, line_nos):
    import ast  # function-scope: see _python_tree

    tree = _python_tree(full_path)
    if tree is None or tree is TOO_DEEP:  # no owner named: the draft omits --symbol
        return None
    kinds = (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)
    spans = []  # (start, end, dotted name)

    # `prefix` is None once the chain from the module is broken: a dotted
    # anchor walks only definition bodies (`_python_symbol_ranges`), so a def
    # inside an `if` or `try` is named bare, which matches at any depth.
    def walk(body, prefix):
        for node in body:
            if isinstance(node, kinds):
                start = min([node.lineno] + [d.lineno for d in node.decorator_list])
                end = getattr(node, "end_lineno", None) or node.lineno
                name = node.name if prefix is None else prefix + node.name
                spans.append((start, end, name))
                walk(node.body, None if prefix is None else name + ".")
            else:
                for field in ("body", "orelse", "finalbody", "handlers"):
                    walk(getattr(node, field, None) or [], None)

    walk(tree.body, "")
    out: dict = {}
    for line in line_nos:
        inside = [s for s in spans if s[0] <= line <= s[1]]
        # Innermost: the latest start, which nesting makes the narrowest.
        out[line] = max(inside, key=lambda s: s[0])[2] if inside else None
    return out


def _shell_enclosing(full_path: str, line_nos):
    try:
        with open(full_path, "r", encoding="utf-8") as fh:
            lines = fh.read().split("\n")
    except (OSError, UnicodeDecodeError):  # @reg 0525
        return None
    name = r"[A-Za-z_][A-Za-z0-9_:.-]*"
    named = re.compile(r"(?:^|\s)(?:function\s+(?P<a>" + name + r")\s*\{"
                       r"|(?:function\s+)?(?P<b>" + name + r")\s*\(\s*\))")
    # A function ends at the first `}` alone on a line indented no deeper than
    # its definition (or on the definition line itself, for a one-liner).
    # Unlike `_shell_symbol_ranges`, which errs wide because a wide range only
    # delivers more, this names an owner, and top-level code after a function
    # credited to it would put a wrong --symbol in the draft. No closing brace
    # found: up to the next definition, as there.
    spans = []
    for i, line in enumerate(lines, 1):
        if line.lstrip().startswith("#"):
            continue
        hit = named.search(line)
        if not hit:
            continue
        indent = len(line) - len(line.lstrip())
        end = i if line.rstrip().endswith("}") else None
        if end is None:
            for j in range(i + 1, len(lines) + 1):
                text = lines[j - 1]
                if text.strip() == "}" and len(text) - len(text.lstrip()) <= indent:
                    end = j
                    break
        spans.append((i, end, hit.group("a") or hit.group("b")))
    out: dict = {}
    for line in line_nos:
        owner = None
        for k, (start, end, name) in enumerate(spans):
            stop = end if end is not None else (
                spans[k + 1][0] - 1 if k + 1 < len(spans) else len(lines))
            if start <= line <= stop:
                owner = name  # later starts are nested deeper: keep the last
        out[line] = owner
    return out


def resolve_symbol(root: str, spec: str) -> tuple[bool, str]:
    """Check a ``path::symbol`` anchor. Returns (ok, detail).

    Python is resolved by AST -- the one form that makes a rename fail loudly.
    Shell is resolved by a function-definition regex. Anything else falls back to
    "the file exists", and says so, rather than pretending to have checked.
    """
    if "::" not in spec:
        return False, f"symbol {spec!r} is not 'path::name'"
    rel, _, name = spec.partition("::")
    rel, name = rel.strip(), name.strip()
    full = os.path.join(root, rel)
    if not os.path.isfile(full):
        return False, f"no such file: {rel}"
    if not name:
        return False, f"symbol {spec!r} has an empty name"

    if rel.endswith(".py"):
        tree = _python_tree(full)
        if tree is TOO_DEEP:
            # Not verified, and said so: refusing the anchor would block lint
            # over this interpreter's limits, not the anchor's correctness.
            return True, ("file too deeply nested to parse safely before "
                          "Python 3.12 (symbol not verified)")
        if tree is not None and _tree_defines(tree, name):
            return True, "resolved by AST"
        return False, f"{rel} defines no {name!r}"

    if rel.endswith((".sh", ".bash")) or _looks_like_shell(full):
        # Line by line, so a whole-line comment can be skipped: prose about a
        # function is not the function, and `# old_name() { ... }` left behind
        # by a rename resolved an anchor to code that no longer runs. That is
        # the wrong direction for an ERROR rule -- it reports the symbol as
        # present when nothing defines it.
        #
        # Only FULL-LINE comments, matching langset.iter_code_lines: stripping
        # from the first `#` would have to know about strings and `${x:-#}`.
        # A definition inside a heredoc still counts, and always did; telling
        # one from real code needs a shell parser, not a regex.
        pat = re.compile(_SH_DEF_TMPL.format(name=re.escape(name)))
        try:
            with open(full, "r", encoding="utf-8") as fh:
                for line in fh:
                    if line.lstrip().startswith("#"):
                        continue
                    if pat.search(line):
                        return True, "resolved by shell function definition"
        except (OSError, UnicodeDecodeError):
            return False, f"cannot read {rel}"
        return False, f"{rel} defines no {name}()"

    return True, "file exists (symbol not verified for this file type)"


def _looks_like_shell(full_path: str) -> bool:
    """Shebang sniff, for a shell script with no ``.sh`` extension."""
    try:
        with open(full_path, "r", encoding="utf-8") as fh:
            first = fh.readline(200)
    except (OSError, UnicodeDecodeError):
        return False
    return first.startswith("#!") and ("sh" in first or "bash" in first)
