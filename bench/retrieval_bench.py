#!/usr/bin/env python3
"""Measure what `reg hook` retrieves, against a repository's own history.

A LABEL is a pair ``(code_file, record_id)`` taken from one commit `C` that
changed both -- the commit is the evidence that the record was relevant to that
edit. The question this answers is whether an agent editing `code_file`, with
the registry exactly as it stood at `C^`, would have been shown `record_id`
before making the change.

Four retrieval methods are run over the same labels:

  reg        `reg --root <C^ tree> hook` with a synthetic PostToolUse payload
  grep       `grep -rl <code_file> docs/registry docs/adr` at `C^`
  agents     AGENTS.md wholesale at `C^`
  none       the null method: nothing retrieved, 0 bytes, recall 0

It is a development instrument, not part of the `reg` CLI, and runs from a
checkout. The repository measured needs a registry and a history in which
records and code were changed together.

Usage:

    python3 -B bench/retrieval_bench.py --repo <repository> [--since <date>]

`--reg` defaults to the reg.py beside this directory. Run it twice -- once with
that, once with the copy in a `git worktree` of an older commit -- to compare
two retrieval policies over one fixed set of labels.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from collections import Counter, OrderedDict

#: A record id as it appears at the head of a record filename: ADR-0238-....md
RECORD_RE = re.compile(r"^([A-Z]+-\d{4})-")
#: A detailed block header, as `_render_record(compact=True)` writes it.
DETAIL_RE = re.compile(r"^- ([A-Z]+-\d{4})\s+\[")
#: The two tail families: `_name_tail` and `_retired_tail`.
TAIL_LINE_RE = re.compile(r"^(?:- \.\.\. \d+ more, NOT detailed:|\d+ retired:)")
TAIL_ID_RE = re.compile(r"([A-Z]+-\d{4})\[")

#: Where a record may live. The benchmark's baselines are specified against
#: these two literal directories, so they are not read from `.reg/config`:
#: a config that moved them would change what the BASELINE greps, which is not
#: the thing being measured.
RECORD_DIRS = ("docs/registry", "docs/adr")

METHODS = ("none", "grep", "agents", "reg")


class BenchError(RuntimeError):
    """A retrieval method failed on one label. Counted, never fatal."""


# ---------------------------------------------------------------------------
# git
# ---------------------------------------------------------------------------

def git(repo: str, *args: str) -> str:
    """Run one git command in `repo` and return its stdout."""
    out = subprocess.run(
        ["git", "-C", repo, *args],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
    return out.stdout.decode("utf-8", "replace")


def exists_at(repo: str, rev: str, path: str) -> bool:
    """True when `path` names an object in `rev`. Files and trees alike."""
    return subprocess.run(
        ["git", "-C", repo, "cat-file", "-e", f"{rev}:{path}"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0


def parent_of(repo: str, sha: str) -> "str | None":
    """The first parent of `sha`, or None for a root commit."""
    parents = git(repo, "rev-list", "--parents", "-n", "1", sha).split()
    return parents[1] if len(parents) > 1 else None


def commits_with_files(repo: str, since: "str | None"):
    """Yield `(sha, [changed path, ...])` newest first, for `--since since`
    (the whole history when `since` is None).

    A merge shows no paths under `--name-only` and therefore contributes no
    labels; it is yielded with an empty list rather than filtered out, so the
    commit count printed at the end is the count git itself reports.
    """
    window = [f"--since={since}"] if since else []
    raw = git(repo, "log", *window, "--name-only", "--format=%x01%H")
    for chunk in raw.split("\x01"):
        if not chunk.strip():
            continue
        lines = chunk.splitlines()
        yield lines[0].strip(), [ln.strip() for ln in lines[1:] if ln.strip()]


# ---------------------------------------------------------------------------
# labels
# ---------------------------------------------------------------------------

def split_changed(paths):
    """Split one commit's changed paths into `(record ids, code files)`.

    A record id is the `PREFIX-NNNN` head of a filename under a record
    directory; a code file is anything outside `docs/` and `.reg/`.
    """
    records: "OrderedDict[str, str]" = OrderedDict()
    code = []
    for path in paths:
        head = os.path.dirname(path)
        if head in RECORD_DIRS:
            match = RECORD_RE.match(os.path.basename(path))
            if match:
                records.setdefault(match.group(1), path)
            continue
        if path.startswith("docs/") or path.startswith(".reg/"):
            continue
        code.append(path)
    return records, code


def collect_labels(repo: str, since: "str | None"):
    """Every label, plus a Counter of why candidate pairs were dropped.

    A pair survives only when the registry, the record and the code file all
    existed at `C^`: a record created by the same commit cannot have been
    retrieved before that commit's edit, and asking for it would measure the
    benchmark's own anachronism rather than the retrieval policy.
    """
    labels, dropped = [], Counter()
    commits = 0
    for sha, paths in commits_with_files(repo, since):
        commits += 1
        records, code = split_changed(paths)
        if not records or not code:
            continue
        parent = parent_of(repo, sha)
        if parent is None:
            dropped["no parent commit"] += len(records) * len(code)
            continue
        if not exists_at(repo, parent, ".reg/config"):
            dropped["no registry at C^"] += len(records) * len(code)
            continue
        live_code = [c for c in code if exists_at(repo, parent, c)]
        dropped["code file absent at C^"] += (len(code) - len(live_code)) * len(records)
        live_records = {rid: path for rid, path in records.items()
                        if exists_at(repo, parent, path)}
        dropped["record absent at C^"] += (
            (len(records) - len(live_records)) * len(live_code))
        for code_file in live_code:
            for rid, rec_path in live_records.items():
                labels.append({"commit": sha, "parent": parent,
                               "code_file": code_file, "record_id": rid,
                               "record_path": rec_path})
    return labels, dropped, commits


# ---------------------------------------------------------------------------
# the tree under test
# ---------------------------------------------------------------------------

def archive_parent(repo: str, parent: str, code_files, dest: str) -> None:
    """Extract `C^`'s registry, AGENTS.md and the named code files into `dest`.

    `git archive` fails the whole command on a path that is not in the tree, so
    every path is tested first. The code files have already been tested by the
    label filter; `docs`, `.reg` and `AGENTS.md` have not.
    """
    wanted = [p for p in ("docs", ".reg", "AGENTS.md") if exists_at(repo, parent, p)]
    wanted.extend(code_files)
    os.makedirs(dest, exist_ok=True)
    # stderr to DEVNULL, not PIPE: nothing reads a pipe here, and `git archive`
    # filling one would deadlock the very run it was meant to diagnose. The
    # return codes below are the diagnosis.
    archive = subprocess.Popen(
        ["git", "-C", repo, "archive", parent, *wanted],
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    untar = subprocess.Popen(["tar", "-x", "-C", dest], stdin=archive.stdout)
    archive.stdout.close()
    untar.communicate()
    archive.wait()
    if archive.returncode or untar.returncode:
        raise BenchError(f"archive {parent[:8]} failed")


# ---------------------------------------------------------------------------
# the methods
# ---------------------------------------------------------------------------

def parse_hook_context(context: str):
    """Split one `additionalContext` into `(detailed ids, tail ids)`.

    An id is *detailed* when it heads a rendered block and *tailed* when it is
    only named on a withheld-or-retired line. The two are told apart by the
    line they sit on, not by position in the text: `- ... N more, NOT detailed:`
    and `N retired:` are the only lines that name an id without rendering it.
    """
    detail, tail = [], []
    for line in context.splitlines():
        if TAIL_LINE_RE.match(line):
            tail.extend(TAIL_ID_RE.findall(line))
            continue
        match = DETAIL_RE.match(line)
        if match:
            detail.append(match.group(1))
    return detail, tail


def run_hook(reg: str, root: str, code_file: str, timeout: int,
             budget: "int | None" = None):
    """`reg --root root hook` for one file; `(detail ids, tail ids, bytes)`.

    The payload is the shape Claude Code sends on PostToolUse. `--root` is
    explicit so the hook cannot resolve a different repository, and
    `REG_HOOK_NO_DEDUP=1` stops the per-session state from emptying the second
    and later answers -- a benchmark asks every question as if it were the first.
    """
    payload = json.dumps({
        "session_id": "bench",
        "hook_event_name": "PostToolUse",
        "tool_input": {"file_path": os.path.join(root, code_file)},
        "cwd": root,
    })
    env = dict(os.environ, REG_HOOK_NO_DEDUP="1")
    env.pop("REG_HOOK_DISABLE", None)
    # A benchmark is not a session: 373 synthetic invocations must not land in
    # whatever retrieval audit the operator happens to have running.
    env.pop("REG_HOOK_LOG", None)
    argv = [sys.executable, "-B", reg, "--root", root, "hook"]
    if budget is not None:
        # The cap the archived `.reg/config` names is the DEFAULT, not a law:
        # `--budget` is how a proposed `hook_budget` gets priced against the
        # same labels rather than argued about. Left unset, the registry at
        # `C^` decides, which is what "what would have happened" means.
        argv += ["--budget", str(budget)]
    try:
        proc = subprocess.run(
            argv,
            input=payload.encode(), stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, env=env, timeout=timeout)
    except subprocess.TimeoutExpired:
        raise BenchError(f"hook timed out on {code_file}")
    if proc.returncode != 0:
        raise BenchError(
            f"hook exit {proc.returncode} on {code_file}: "
            f"{proc.stderr.decode('utf-8', 'replace').strip()[:200]}")
    out = proc.stdout.decode("utf-8", "replace").strip()
    if not out:
        # SILENCE IS NOT A MISS, and it is not an error either -- it is a third
        # outcome the caller has to be able to see. `cmd_hook` ends in
        # `except Exception: return EXIT_OK`, so a registry shape this CLI
        # cannot read produces exactly what "no record governs this file"
        # produces: exit 0 and nothing on stdout. Scoring the two the same way
        # would let a CLI that failed on half the labels look merely
        # unlucky -- and this benchmark compares two CLIs against archived
        # registries NEWER than one of them.
        return [], [], 0
    try:
        context = json.loads(out)["hookSpecificOutput"]["additionalContext"]
    except (ValueError, KeyError, TypeError) as exc:
        raise BenchError(f"unparsable hook output on {code_file}: {exc}")
    detail, tail = parse_hook_context(context)
    return detail, tail, len(context)


def probe_silence(reg: str, root: str, code_file: str, timeout: int) -> str:
    """Why did the hook say nothing? `"no records"` or `"swallowed"`.

    `reg query --file` asks the SAME question through a command that is not
    fail-silent: it loads the same store, and a CONFIG it cannot parse exits
    non-zero instead of returning an empty answer. So a silent hook plus a
    loud, empty `query` is genuinely "nothing governs this file", while a
    silent hook plus a `query` that either fails or finds records is the hook
    swallowing something.

    The separation is only that wide. An unparsable RECORD lands in
    `Store.errors`, which `cmd_query` never consults, so `query` exits 0 with
    a possibly-empty answer and this probe calls it "no records". Records that
    fail to load are invisible to both commands alike.

    Run ONLY on a silent hook, so it costs nothing on the common path.
    """
    try:
        proc = subprocess.run(
            [sys.executable, "-B", reg, "--root", root,
             "query", "--file", code_file, "-q"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
    except subprocess.TimeoutExpired:
        return "swallowed"
    if proc.returncode != 0:
        return "swallowed"
    return "swallowed" if proc.stdout.strip() else "no records"


def run_grep(root: str, code_file: str):
    """`grep -rl <code_file> docs/registry docs/adr`; `(record ids, bytes)`.

    Bytes are what the method would make a reader consume: the full size of
    every file it returns, since a filename list is only useful once the files
    behind it are read.
    """
    dirs = [d for d in RECORD_DIRS if os.path.isdir(os.path.join(root, d))]
    if not dirs:
        return [], 0
    proc = subprocess.run(["grep", "-rlF", "--", code_file, *dirs],
                          cwd=root, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE)
    # grep exits 1 for "no match", which is an answer, not a failure.
    if proc.returncode not in (0, 1):
        raise BenchError(f"grep exit {proc.returncode} on {code_file}")
    ids, total = [], 0
    for rel in proc.stdout.decode("utf-8", "replace").split():
        match = RECORD_RE.match(os.path.basename(rel))
        if match:
            ids.append(match.group(1))
        try:
            total += os.path.getsize(os.path.join(root, rel))
        except OSError:
            pass
    return ids, total


def read_agents(root: str):
    """AGENTS.md at `C^` as `(text, bytes)`; `("", 0)` when it is not there."""
    path = os.path.join(root, "AGENTS.md")
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as fh:
            text = fh.read()
    except OSError:
        return "", 0
    return text, os.path.getsize(path)


# ---------------------------------------------------------------------------
# scoring
# ---------------------------------------------------------------------------

class Tally:
    """One method's outcomes over the labels: hits, bytes, and its errors."""

    def __init__(self, name: str):
        self.name = name
        self.detail = 0
        self.tail = 0
        self.total = 0
        self.byte_samples: list[int] = []
        self.errors = 0
        #: Labels the method answered with NOTHING AT ALL -- zero bytes. Its own
        #: column because a method that says nothing and a method that says the
        #: wrong thing are different failures with different fixes, and for
        #: `reg` in particular silence is also what an internally-failed hook
        #: looks like. See `probe_silence` for how the two are told apart.
        self.silent = 0

    def record(self, in_detail: bool, in_tail: bool, nbytes: int) -> None:
        self.total += 1
        self.detail += 1 if in_detail else 0
        self.tail += 1 if (in_detail or in_tail) else 0
        self.silent += 1 if nbytes == 0 else 0
        self.byte_samples.append(nbytes)

    def fail(self) -> None:
        self.errors += 1


def quantile(values, fraction: float) -> int:
    """The value at the nearest index to `fraction` of the way through.

    No interpolation: every sample is a real byte count a real invocation
    emitted, and an averaged one is a number nothing ever produced.
    Returns 0 for an empty sample -- the null method has no invocations.
    """
    if not values:
        return 0
    ordered = sorted(values)
    index = max(0, min(len(ordered) - 1,
                       int(round(fraction * (len(ordered) - 1)))))
    return ordered[index]


def format_table(tallies) -> str:
    """The one table: recall and cost per method, as `.md` will carry it."""
    header = ("| method | labels | recall@detail | recall@tail | median bytes "
              "| p90 bytes | silent | errors |")
    rule = "|---|---|---|---|---|---|---|---|"
    rows = [header, rule]
    for tally in tallies:
        n = tally.total or 1
        rows.append(
            f"| {tally.name} | {tally.total} "
            f"| {tally.detail / n:.1%} ({tally.detail}) "
            f"| {tally.tail / n:.1%} ({tally.tail}) "
            f"| {quantile(tally.byte_samples, 0.5)} "
            f"| {quantile(tally.byte_samples, 0.9)} "
            f"| {tally.silent} "
            f"| {tally.errors} |")
    return "\n".join(rows)


# ---------------------------------------------------------------------------
# the run
# ---------------------------------------------------------------------------

def score_commit(labels, root: str, reg: str, tallies, silence, timeout: int,
                 budget=None) -> None:
    """Every label of one commit, against the tree already extracted at `root`.

    The three file-keyed methods are computed once per code file and reused
    across that file's records: the hook's answer does not depend on which
    record we are asking about, only on the file and the registry state.

    `silence` accumulates WHY each silent hook answer was silent, per label,
    so the `silent` column in the table can be read rather than guessed at.
    """
    agents_text, agents_bytes = read_agents(root)
    hook_cache, grep_cache, why_cache = {}, {}, {}
    for label in labels:
        code_file, rid = label["code_file"], label["record_id"]

        tallies["none"].record(False, False, 0)

        if code_file not in grep_cache:
            try:
                grep_cache[code_file] = run_grep(root, code_file)
            except BenchError:
                grep_cache[code_file] = None
        found = grep_cache[code_file]
        if found is None:
            tallies["grep"].fail()
        else:
            ids, nbytes = found
            tallies["grep"].record(rid in ids, rid in ids, nbytes)

        hit = rid in agents_text
        tallies["agents"].record(hit, hit, agents_bytes)

        if code_file not in hook_cache:
            try:
                hook_cache[code_file] = run_hook(
                    reg, root, code_file, timeout, budget)
            except BenchError as exc:
                hook_cache[code_file] = None
                print(f"  reg: {exc}", file=sys.stderr)
        answer = hook_cache[code_file]
        if answer is None:
            tallies["reg"].fail()
        else:
            detail, tail, nbytes = answer
            tallies["reg"].record(rid in detail, rid in tail, nbytes)
            if nbytes == 0:
                if code_file not in why_cache:
                    why_cache[code_file] = probe_silence(
                        reg, root, code_file, timeout)
                silence[why_cache[code_file]] += 1


def group_by_commit(labels):
    """`OrderedDict` of sha -> its labels, preserving `git log` order."""
    grouped: "OrderedDict[str, list]" = OrderedDict()
    for label in labels:
        grouped.setdefault(label["commit"], []).append(label)
    return grouped


def run(args) -> int:
    repo = os.path.abspath(args.repo)
    reg = os.path.abspath(args.reg)
    if not os.path.isfile(reg):
        print(f"retrieval_bench: --reg {args.reg}: not a file", file=sys.stderr)
        return 2

    labels, dropped, commits = collect_labels(repo, args.since)
    grouped = group_by_commit(labels)
    print(f"# retrieval benchmark: {len(labels)} labels from "
          f"{len(grouped)} commits ({commits} scanned since "
          f"{args.since or 'the first commit'})")
    print(f"# reg under test: {reg}"
          + (f" (hook_budget forced to {args.budget})" if args.budget else ""))
    for reason, count in sorted(dropped.items()):
        print(f"# excluded pairs, {reason}: {count}")
    print("#")
    print("# recall@detail: the record was rendered in the detailed section.")
    print("# recall@tail:   it was rendered OR named on a withheld/retired "
          "line (cumulative).")
    print("# For the baselines the two are the same number: neither has a "
          "tail, so the")
    print("# convention is to repeat the recall rather than print n/a.")
    print("# silent:        the method answered with nothing at all (0 bytes).")
    print("#                `reg hook` is fail-silent by design, so the line "
          "below splits")
    print("#                its silence with `reg query --file`, which is not.")
    print("#")

    tallies = {name: Tally(name) for name in METHODS}
    silence: Counter = Counter()
    # ONE scratch directory for the whole run, removed by the library's own
    # cleanup. Each commit's tree is a subdirectory of it, removed as soon as
    # that commit is scored -- `docs/` is ~9 MB and 39 commits carry labels
    # today, so holding them all would cost hundreds of megabytes to no end.
    with tempfile.TemporaryDirectory(prefix="reg-bench-") as scratch:
        for index, (sha, commit_labels) in enumerate(grouped.items(), start=1):
            if args.progress_every and index % args.progress_every == 0:
                print(f"[{index}/{len(grouped)}] {sha[:8]}", file=sys.stderr)
            tree = os.path.join(scratch, sha[:12])
            try:
                archive_parent(repo, commit_labels[0]["parent"],
                               sorted({lbl["code_file"] for lbl in commit_labels}),
                               tree)
            except BenchError as exc:
                print(f"  {exc}", file=sys.stderr)
                continue
            try:
                score_commit(commit_labels, tree, reg, tallies, silence,
                             args.timeout, args.budget)
            finally:
                shutil.rmtree(tree, ignore_errors=True)

    print(f"# reg silence: {silence['no records']} label(s) had no record "
          f"anchored to the file, {silence['swallowed']} were the hook "
          f"swallowing a failure.")
    print(format_table([tallies[name] for name in METHODS]))
    return 0


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        description="Measure reg's hook retrieval against a repository's history.")
    p.add_argument("--reg",
                   default=os.path.join(os.path.dirname(os.path.dirname(
                       os.path.realpath(__file__))), "reg.py"),
                   help="the reg.py to measure (a worktree's copy compares two "
                        "policies over one set of labels)")
    p.add_argument("--repo", default=".", help="repository to take labels from")
    p.add_argument("--since",
                   help="git log --since; the default takes the whole history")
    p.add_argument("--progress-every", type=int, default=5, metavar="N",
                   help="print a progress line to stderr every N commits")
    p.add_argument("--budget", type=int, metavar="BYTES",
                   help="override hook_budget for every invocation, to price a "
                        "proposed cap against the same labels")
    p.add_argument("--timeout", type=int, default=120, metavar="SECONDS",
                   help="per-hook-invocation timeout")
    return p


def main(argv=None) -> int:
    return run(build_parser().parse_args(argv))


if __name__ == "__main__":
    sys.exit(main())
