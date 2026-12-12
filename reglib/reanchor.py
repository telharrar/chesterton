"""reanchor -- carry records' anchors across a file or directory rename.

A `git mv` turns every record anchored to the old path into a blocking
`dangling-glob` error, and before this module the only repair was by hand:
one rename of a heavily cited file was 21 edits before anything could be
committed (TODO-0326).

What this changes, and what it deliberately does not:

* **Only anchors that are broken.** An `affects` glob or a `symbols` path is
  rewritten only when it currently matches nothing. A live glob is the author's
  statement about what it governs, and a rename is not evidence that the
  statement changed -- `setup_*.sh` still governs a renamed `setup_x.sh`.
* **Only with one answer.** A broken anchor that a rename touches is rewritten
  when exactly ONE rewrite resolves; none or several are reported, never
  guessed. Several happens: a directory split across two destinations derives
  two prefix mappings for the same old directory.
* **`check` commands are machine-read, so they follow.** A check naming a path
  that no longer exists is broken whatever it was meant to decide, and it is
  broken silently -- `! bash tests/gone.sh` exits 0, which `verify` reads as
  REOPEN. The old path is replaced only where it stands as a whole path.
* **Prose is reported, not rewritten.** A title, reason or body naming the old
  path may be describing history ("was called X until"), and that is the
  author's call.
* **Coverage that went quietly** is reported too: a glob that still matches
  something, matched the old path, and does not match the new one. Nothing
  fails when that happens, which is why it is said.

Renames come from one of two places: `git diff -M` against a ref (the common
case, and the one lint can point at without being remembered), or an explicit
OLD NEW pair for a rename git cannot see -- a plain `mv` whose new side is not
yet tracked.
"""

from __future__ import annotations

import os
import re
from dataclasses import dataclass, field

from . import anchors
from . import atomic
from . import frontmatter
from . import lint as lint_mod


class ReanchorError(ValueError):
    """A usage or tree problem the caller must fix; nothing has been written."""


@dataclass
class Change:
    rec_path: str
    rec_id: str
    field: str       # "affects" | "symbols" | "check"
    old: str
    new: str


@dataclass
class Plan:
    renames: list[tuple[str, str]]
    source: str
    changes: list[Change] = field(default_factory=list)
    #: (rec_path, rec_id, field, value, reason) -- broken, rename-related, no single answer.
    unresolved: list[tuple[str, str, str, str, str]] = field(default_factory=list)
    #: (rec_path, rec_id, glob, old, new) -- live glob that covered old and not new.
    lost: list[tuple[str, str, str, str, str]] = field(default_factory=list)
    #: (rec_path, line_no, text) -- prose naming a path that was renamed away.
    mentions: list[tuple[str, int, str]] = field(default_factory=list)


# ---------------------------------------------------------------------------
# where renames come from
# ---------------------------------------------------------------------------

def git_renames(root: str, ref: str = "HEAD") -> list[tuple[str, str]] | None:
    """Renames between `ref` and the work tree, as git's -M detection sees them.

    None when git cannot answer (no git, not a work tree, unknown ref) --
    distinct from an empty list, which is "git looked and saw no rename".
    The new side must be tracked for git to pair it: a `git mv` is, a plain
    `mv` is not until it is added. Paths are repository-relative, which is
    what anchors are written in, even when `root` is a subdirectory.
    """
    import subprocess
    try:
        top = subprocess.run(["git", "-C", root, "rev-parse", "--show-prefix"],
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                             timeout=10, check=True)
        out = subprocess.run(["git", "-C", root, "diff", "-M", "--name-status",
                              "--diff-filter=R", "-z", ref, "--", "."],
                             stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                             timeout=30, check=True)
    except (OSError, subprocess.CalledProcessError, subprocess.TimeoutExpired):
        return None
    prefix = top.stdout.decode("utf-8", "replace").strip()
    fields = out.stdout.decode("utf-8", "replace").split("\0")
    pairs: list[tuple[str, str]] = []
    i = 0
    # -z --name-status: "R<score>\0old\0new\0" per rename. git prints paths
    # relative to the TOP of the work tree; a registry rooted in a
    # subdirectory anchors relative to itself, so the prefix comes off.
    while i + 2 < len(fields) and fields[i].startswith("R"):
        old, new = fields[i + 1], fields[i + 2]
        if prefix:
            if not (old.startswith(prefix) and new.startswith(prefix)):
                i += 3
                continue
            old, new = old[len(prefix):], new[len(prefix):]
        pairs.append((old, new))
        i += 3
    return pairs


def explicit_renames(root: str, old: str, new: str, tree_files: list[str]) -> list[tuple[str, str]]:
    """File pairs for `reg reanchor OLD NEW`, which may name a file or a directory."""
    old = lint_mod._normalise_glob(old)
    new = lint_mod._normalise_glob(new)
    if not old or not new or old == new:
        raise ReanchorError("give two different repository-relative paths")
    if any(ch in old + new for ch in lint_mod._GLOB_META):
        raise ReanchorError("OLD and NEW are paths, not globs")
    full_new = os.path.join(root, new)
    if os.path.isdir(full_new):
        pairs = [(old + f[len(new):], f) for f in tree_files if f.startswith(new + "/")]
        if not pairs:
            raise ReanchorError(f"{new} holds no file this registry can see")
        return pairs
    if os.path.lexists(full_new):
        return [(old, new)]
    raise ReanchorError(f"{new} does not exist; name where the file is NOW")


# ---------------------------------------------------------------------------
# the plan
# ---------------------------------------------------------------------------

def _prefix_maps(pairs: list[tuple[str, str]]) -> set[tuple[str, str]]:
    """Every (old_prefix, new_prefix) the renames imply, file-level included.

    `data/foo/x/y.py -> data/bar/x/y.py` implies `data/foo -> data/bar` by
    stripping the common trailing components. A file renamed in place implies
    only itself. Conflicts are kept, not resolved: they are how a directory
    split across two destinations shows up, and `_candidates` refuses those.
    """
    maps: set[tuple[str, str]] = set()
    for old, new in pairs:
        maps.add((old, new))
        o, n = old.split("/"), new.split("/")
        while len(o) > 1 and len(n) > 1 and o[-1] == n[-1]:
            o, n = o[:-1], n[:-1]
            maps.add(("/".join(o), "/".join(n)))
    return maps


def _apply(value: str, old: str, new: str) -> str | None:
    if value == old:
        return new
    if value.startswith(old + "/"):
        return new + value[len(old):]
    return None


def _literal_head(glob: str) -> str:
    """The part of a glob before its first metacharacter's segment."""
    out = []
    for seg in glob.split("/"):
        if any(ch in seg for ch in lint_mod._GLOB_META):
            break
        out.append(seg)
    return "/".join(out)


def _candidates(value: str, maps, ok) -> tuple[bool, list[str]]:
    """(touched, resolving rewrites) of one broken anchor.

    A mapping applies to a glob only through its literal head: `data/foo/*.py`
    follows `data/foo -> data/bar`, but `data/fo*/x.py` names no directory a
    rename can be said to have moved, and is left for a human.
    """
    head = _literal_head(value)
    touched, results = False, set()
    for old, new in maps:
        if head != value and not (head == old or head.startswith(old + "/")):
            continue
        got = _apply(value, old, new)
        if got is None:
            continue
        touched = True
        if ok(got):
            results.add(got)
    return touched, sorted(results)


def _path_re(path: str) -> re.Pattern:
    # A whole path: not preceded or followed by anything a path can contain.
    # `tests/a.sh` must not match inside `tests/a.sh.bak` or `xtests/a.sh`.
    return re.compile(r"(?<![\w./-])%s(?![\w.-])" % re.escape(path))


def plan(store, pairs: list[tuple[str, str]], source: str,
         tree_files: list[str] | None = None) -> Plan:
    root = store.root
    if tree_files is None:
        tree_files = list(anchors.iter_repo_files(root, store.config.skip_dirs, for_scan=False))
    result = Plan(renames=list(pairs), source=source)
    if not pairs:
        return result
    maps = _prefix_maps(pairs)
    # Only renames whose old side is really gone: `git diff -M` also pairs a
    # copy-then-edit when the original was deleted, but never a path that is
    # still here, and an explicit pair naming a live OLD changes nothing.
    gone = [(o, n) for o, n in pairs if not os.path.lexists(os.path.join(root, o))]
    gone_dirs = {(o, n) for o, n in maps
                 if not os.path.lexists(os.path.join(root, o))
                 and sum(1 for oo, _ in maps if oo == o) == 1}

    def glob_ok(g: str) -> bool:
        return lint_mod._glob_hits_anything(root, g, tree_files)

    def symbol_ok(s: str) -> bool:
        return anchors.resolve_symbol(root, s)[0]

    for rec in store.records:
        for glob in rec.affects:
            raw = glob.strip()
            normal = lint_mod._normalise_glob(raw)
            if not raw:
                continue
            if glob_ok(normal):
                # Live: never rewritten. Only said, if it quietly stopped
                # covering a file it used to.
                if any(ch in normal for ch in lint_mod._GLOB_META):
                    for o, n in gone:
                        if anchors.match_glob(normal, o) and not anchors.match_glob(normal, n):
                            result.lost.append((rec.path, rec.id, raw, o, n))
                continue
            touched, got = _candidates(normal, maps, glob_ok)
            if not touched:
                continue
            if len(got) == 1:
                result.changes.append(Change(rec.path, rec.id, "affects", raw, got[0]))
            else:
                why = ("no rewrite matches a file" if not got
                       else "the rename allows " + ", ".join(repr(g) for g in got))
                result.unresolved.append((rec.path, rec.id, "affects", raw, why))
        for sym in rec.symbols:
            raw = sym.strip()
            if not raw or "::" not in raw or symbol_ok(raw):
                continue
            path, _, name = raw.partition("::")
            path = path.strip()
            touched, got = _candidates(
                path, maps, lambda p, name=name: symbol_ok(f"{p}::{name.strip()}"))
            if not touched:
                continue
            if len(got) == 1:
                result.changes.append(Change(rec.path, rec.id, "symbols", raw,
                                             f"{got[0]}::{name.strip()}"))
            else:
                why = ("the symbol is not found at the new path" if not got
                       else "the rename allows " + ", ".join(repr(g) for g in got))
                result.unresolved.append((rec.path, rec.id, "symbols", raw, why))
        check = str(rec.meta.get("check", "") or "")
        if check:
            new_check = check
            for o, n in gone:
                new_check = _path_re(o).sub(n, new_check)
            for o, n in sorted(gone_dirs, key=lambda m: -len(m[0])):
                new_check = re.sub(r"(?<![\w./-])%s(?=/)" % re.escape(o), n, new_check)
            if new_check != check:
                result.changes.append(Change(rec.path, rec.id, "check", check, new_check))

    # Prose: every line of every record that names a gone path, outside the
    # three fields above.
    olds = [(o, _path_re(o)) for o, _ in gone]
    for rec in store.records:
        text = _read(os.path.join(root, rec.path))
        if text is None:
            continue
        key = None
        for line_no, line in enumerate(text.splitlines(), 1):
            m = re.match(r"^([a-z_][a-z0-9_]*):", line)
            if m:
                key = m.group(1)
            elif line.strip() == frontmatter.DELIM:
                key = None
            if key in ("affects", "symbols", "check"):
                continue
            if any(rx.search(line) for _, rx in olds):
                result.mentions.append((rec.path, line_no, line.strip()[:120]))
    return result


# ---------------------------------------------------------------------------
# writing
# ---------------------------------------------------------------------------

def _read(full: str) -> str | None:
    try:
        with open(full, "r", encoding="utf-8") as fh:
            return fh.read()
    except (OSError, UnicodeDecodeError, ValueError):
        return None


def _emit(new: str, raw: str) -> str:
    """Quote `new` the way the file quoted the value it replaces, if it did."""
    if raw[:1] in "\"'":
        return '"' + new.replace("\\", "\\\\").replace('"', '\\"') + '"'
    return frontmatter._quote_if_needed(new)


def _rewrite_text(text: str, changes: list[Change]) -> str:
    """Edit only the lines that change, so a record's diff is its anchors.

    Re-rendering through `store.write` would also re-quote every other field
    into canonical form -- correct, and a diff nobody asked for. The result is
    parsed back and compared field by field before anything is written.
    """
    lines = text.split("\n")
    if not lines or lines[0].strip() != frontmatter.DELIM:
        raise ReanchorError("record does not open with a frontmatter fence")
    end = next((i for i in range(1, len(lines)) if lines[i].strip() == frontmatter.DELIM), None)
    if end is None:
        raise ReanchorError("record has no closing frontmatter fence")
    pending = {(c.field, c.old): c.new for c in changes}
    key = None
    for i in range(1, end):
        line = lines[i]
        m = re.match(r"^([a-z_][a-z0-9_]*):(.*)$", line)
        if m:
            key, rest = m.group(1), m.group(2).strip()
            # A scalar on the key's own line: `check` always, and `affects` or
            # `symbols` when it holds one anchor (`symbols: src/a.py::main`),
            # which `Record` reads as a one-item list. Missing that shape left
            # the change pending and failed the whole run.
            if key in ("check", "affects", "symbols") and rest:
                value = frontmatter._unquote(rest, i + 1)
                value = value if key == "check" else value.strip()
                if (key, value) in pending:
                    lines[i] = f"{key}: {_emit(pending.pop((key, value)), rest)}"
            continue
        stripped = line.strip()
        if key in ("affects", "symbols") and stripped.startswith("- "):
            raw = stripped[2:].strip()
            value = frontmatter._unquote(raw, i + 1).strip()
            if (key, value) in pending:
                indent = line[:len(line) - len(line.lstrip())]
                lines[i] = f"{indent}- {_emit(pending.pop((key, value)), raw)}"
    if pending:
        missed = ", ".join(f"{f} {v!r}" for f, v in pending)
        raise ReanchorError(f"could not find {missed} in the header")
    return "\n".join(lines)


def apply(store, the_plan: Plan) -> list[str]:
    """Write every change; returns the record paths written.

    Every record is rewritten and re-parsed in memory FIRST, and only then are
    any written: a failure on the fifth record must not leave four rewritten
    and the tree half-repaired.
    """
    by_rec: dict[str, list[Change]] = {}
    for c in the_plan.changes:
        by_rec.setdefault(c.rec_path, []).append(c)
    staged: list[tuple[str, str]] = []
    for rel, changes in sorted(by_rec.items()):
        full = os.path.join(store.root, rel)
        text = _read(full)
        if text is None:
            raise ReanchorError(f"cannot read {rel}")
        before, _ = frontmatter.split(text)
        new_text = _rewrite_text(text, changes)
        after, _ = frontmatter.split(new_text)
        want = frontmatter.parse(before)
        for c in changes:
            if c.field == "check":
                want["check"] = c.new
            elif isinstance(want[c.field], str):
                want[c.field] = c.new if want[c.field].strip() == c.old else want[c.field]
            else:
                want[c.field] = [c.new if str(v).strip() == c.old else v for v in want[c.field]]
        got = frontmatter.parse(after)
        if got != want:
            raise ReanchorError(f"{rel}: the edited header does not read back as intended; "
                                f"nothing was written")
        staged.append((full, new_text))
    for full, new_text in staged:
        atomic.atomic_write_text(full, new_text)
    return sorted(by_rec)
