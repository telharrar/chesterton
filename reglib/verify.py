"""`reg verify`: evaluate the falsifiers that can be evaluated, and say which cannot.

A `check` is a command that exits 0 when the reopening condition has occurred
and 1 when it has not (SCHEMA.md). This module runs them -- and ONLY this
module: lint, the pre-commit gate and the retrieval hook never reach it, and
reg.py imports it lazily from cmd_verify alone. A `check` is repository-
supplied code, the same class as a Makefile or conftest.py; unlike those, a
YAML field does not look executable, so this runner is conspicuous rather than
convenient: disabled until `.reg/config` says `verify: enabled`, every command
echoed before it runs, a hard timeout, no record written. The one file it does
write is the last outcome per record, in the clone's git dir (ADR-0444).

Four outcomes, never three. "We could not measure it" (UNEVALUABLE), "we
measured it and it holds" (HOLDS), "it has reopened" (REOPEN) and "there was
nothing to measure" (NO-CHECK) never share an exit code: 0 / 5 / 4, with
NO-CHECK moving nothing. REOPEN is 5, not 3, because 3 is every command's
"no repository" (reg.py's EXIT_NOREPO), and a caller branching on the code
alone must not read "not in a repository" as "a falsifier fired".
"""
from __future__ import annotations

import json
import os
import selectors
import signal
import subprocess
import sys
import time
from dataclasses import dataclass, replace

from . import anchors  # for the glob matcher used by --changed

EXIT_OK, EXIT_REOPEN, EXIT_UNEVALUABLE, EXIT_USAGE = 0, 5, 4, 2

#: Lines of a check's own output kept beside an outcome. Enough to carry the
#: line that explains it -- a `command not found`, the count a query returned --
#: without turning one noisy check into the whole report.
OUTPUT_TAIL_LINES = 5
OUTPUT_TAIL_BYTES = 16 * 1024


@dataclass
class Result:
    rec_id: str
    outcome: str
    check: str
    exit_code: int | str | None   # int, "timeout", or None for NO-CHECK
    seconds: float
    output: str                   # stdout+stderr tail, shown for REOPEN/UNEVALUABLE


def select(store, ids, all_: bool, changed: str | None):
    """The records to look at. ids, --all, or --changed REF; none given means --all.

    `--changed` and `--all` are refused TOGETHER rather than one winning: they
    are two different answers to "which records", and a caller that passed both
    has one of them in mind. Silently honouring the other is how a weekly
    `--all` run becomes a no-op nobody notices.
    """
    if changed and all_:
        raise ValueError("--changed and --all are exclusive")
    # Named ids are a THIRD answer to the same question, and until now they won
    # silently: `reg verify ADR-0001 --changed HEAD~1` ran one record and said
    # nothing about the selector it dropped. Refused on the same grounds as the
    # pair above -- a caller who passed both had one of them in mind.
    if ids and (all_ or changed):
        raise ValueError(f"ids and {'--all' if all_ else '--changed'} are exclusive")
    if ids:
        seen, out, missing = set(), [], []
        for tok in ids:
            hits = store.get(tok)
            if not hits:
                missing.append(tok)
            for rec in hits:
                if rec.id not in seen:
                    seen.add(rec.id)
                    out.append(rec)
        # A named id that resolves to nothing is a REFUSAL, not an empty run.
        # Every other path here can legitimately select no record -- a repo with
        # no checks, a diff that touched nothing anchored -- and reports exit 0;
        # a typo'd id reaching that same line would report "everything holds"
        # about a record nobody looked at.
        if missing:
            raise ValueError("no record for " + ", ".join(missing))
        return out
    recs = list(store.records)
    if changed:
        # `--relative` is the whole reason this selects anything at all when the
        # registry root is a SUBDIRECTORY of the git repository. `git diff
        # --name-only` reports paths from the repository root -- `sub/f` -- while
        # an `affects` glob is relative to the STORE root, so every path missed
        # every glob and `--changed` reported "nothing anchored changed" on a
        # diff full of anchored files. Silently: selecting no record is a
        # legitimate exit 0 everywhere else here. `core.quotePath=false` keeps a
        # non-ASCII path a path rather than a C-quoted string that matches
        # nothing, for the same reason.
        proc = subprocess.run(["git", "-c", "core.quotePath=false", "-C", store.root,
                               "diff", "--name-only", "--relative", changed],
                              text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if proc.returncode != 0:
            raise ValueError(f"git diff --name-only {changed}: {proc.stderr.strip()}")
        # UNTRACKED files too. `git diff REF` compares REF with the working
        # tree but lists only what git tracks, so a new file under an anchored
        # glob -- or a new record not yet `git add`ed -- selected nothing, and
        # "nothing anchored changed" is a legitimate exit 0. `ls-files` answers
        # relative to `-C`, the same vocabulary `--relative` gives the diff,
        # and `--exclude-standard` keeps ignored build output out of it.
        untracked = subprocess.run(["git", "-c", "core.quotePath=false", "-C", store.root,
                                    "ls-files", "--others", "--exclude-standard"],
                                   text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if untracked.returncode != 0:
            raise ValueError(f"git ls-files --others: {untracked.stderr.strip()}")
        paths = [anchors.norm_rel(p)
                 for p in proc.stdout.splitlines() + untracked.stdout.splitlines()
                 if p.strip()]
        touched = set(paths)
        # A record is selected when a path it GOVERNS changed, or when the
        # record ITSELF changed. The second half was missing: editing a
        # record's `check:` is the commit that most needs the check run, since
        # the command just changed, and it selected nothing unless an anchored
        # file happened to change as well.
        #
        # `record_matches_path` is THE path->record matcher, the one
        # `Store.for_path` and the retrieval hook already ask. A second one here
        # would let `reg verify --changed` and `reg query --file` disagree about
        # which records govern a file, which is the disagreement the whole
        # anchoring model exists to prevent.
        recs = [r for r in recs
                if anchors.norm_rel(r.path or "") in touched
                or any(anchors.record_matches_path(r.affects, p) for p in paths)]
    return recs


def _run_check(cmd, root, deadline, tail):
    """Drain a pipe under a single deadline, including time spent waiting for EOF."""
    if os.name != "posix":
        raise OSError("check process groups require POSIX")
    with selectors.DefaultSelector() as selector, subprocess.Popen(
            cmd, cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            start_new_session=True) as proc:
        try:
            selector.register(proc.stdout, selectors.EVENT_READ)
            while True:
                left = deadline - time.monotonic()
                if left <= 0 or not selector.select(left):
                    raise TimeoutError
                block = os.read(proc.stdout.fileno(), OUTPUT_TAIL_BYTES)
                if not block:
                    break
                tail.extend(block)
                del tail[:-OUTPUT_TAIL_BYTES]
            # A check may close stdout long before it exits.
            return proc.wait(timeout=max(0, deadline - time.monotonic()))
        finally:
            # Keep the group leader unreaped until after the signal, even
            # when a child inherited the pipe and the leader already exited.
            if proc.returncode is None:
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except ProcessLookupError:  # @reg ADR-0592
                    pass  # The group has already exited.


def _output_tail(data):
    text = data.decode("utf-8", errors="replace").strip()
    return "\n".join(text.splitlines()[-OUTPUT_TAIL_LINES:])


def evaluate(root: str, rec, timeout: float) -> Result:
    """Run one record's check from the repository root and classify the exit.

    The environment is inherited UNCHANGED: no `.env` is sourced and no
    credential is injected. A check that needs a secret must be handed one by
    the caller who invoked `reg verify`, knowingly.
    """
    check = str(rec.meta.get("check", "")).strip()
    if not check:
        return Result(rec.id, "NO-CHECK", "", None, 0.0, "")
    script = os.path.join(root, check)
    # A path-shaped check that names no file is UNEVALUABLE, never a command:
    # handed to `bash -c`, `.reg/checks/none.sh` exits 127, which reads as "the
    # condition has not occurred" to nobody and as an evaluation failure to
    # everyone -- but the message would blame the shell rather than the record.
    if "/" in check and " " not in check and not os.path.isfile(script):
        return Result(rec.id, "UNEVALUABLE", check, None, 0.0, f"no such script: {check}")
    cmd = (["bash", script] if os.path.isfile(script) and " " not in check
           else ["bash", "-o", "pipefail", "-c", check])
    started = time.monotonic()
    data = bytearray()
    try:
        rc = _run_check(cmd, root, started + timeout, data)
    except (TimeoutError, subprocess.TimeoutExpired):
        return Result(rec.id, "UNEVALUABLE", check, "timeout", time.monotonic() - started,
                      f"timeout after {timeout:g}s\n{_output_tail(data)}".strip())
    except (OSError, ValueError, OverflowError) as exc:
        return Result(rec.id, "UNEVALUABLE", check, None, time.monotonic() - started,
                      f"cannot run check: {exc}")
    seconds = time.monotonic() - started
    tail = _output_tail(data)
    if rc == 0:
        return Result(rec.id, "REOPEN", check, 0, seconds, tail)
    if rc == 1:
        return Result(rec.id, "HOLDS", check, 1, seconds, tail)
    # Everything else -- 2 from a misused flag, 127 from a command that is not
    # installed, a signal -- is "we could not measure it". Folding those into
    # HOLDS is the silent degradation this tool exists to refuse: a check that
    # stopped working would report the record as healthy forever.
    return Result(rec.id, "UNEVALUABLE", check, rc, seconds,
                  f"exit {rc}\n{tail}".strip())


# ---------------------------------------------------------------------------
# history: the last outcome per record, so a run can say "newly"
# ---------------------------------------------------------------------------

#: Under the clone's git COMMON dir: per clone, never in the working tree, so
#: nothing has to be ignored and nothing can be committed by accident (ADR-0444).
HISTORY_REL = os.path.join("reg", "verify-last.json")


def history_path(root: str):
    """Where this clone keeps its last outcomes, or a str saying why none."""
    try:
        proc = subprocess.run(["git", "-C", root, "rev-parse", "--path-format=absolute",
                               "--git-common-dir"], text=True,
                              stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    except OSError as exc:
        return f"git could not be run ({exc.strerror})"
    if proc.returncode != 0 or not proc.stdout.strip():
        return "not a git repository, so there is nowhere per-clone to keep it"
    return os.path.join(proc.stdout.strip(), HISTORY_REL)


def _check_key(check: str) -> str:
    """Outcomes are compared only while the command is the same: a REOPEN from
    a rewritten check is a different measurement, not a change of state."""
    import hashlib
    return hashlib.sha1(check.encode("utf-8")).hexdigest()[:12]


def load_history(path: str) -> dict:
    try:
        with open(path, encoding="utf-8") as fh:
            data = json.load(fh)
    except (OSError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def save_history(path: str, known: dict, results, stamp: str) -> None:
    """Merge this run's outcomes in -- a `--changed` run updates the records it
    ran and leaves the rest -- and write atomically. NO-CHECK is not stored:
    there was no measurement to remember."""
    from . import atomic
    for r in results:
        if r.outcome == "NO-CHECK":
            continue
        known[r.rec_id] = {"outcome": r.outcome, "at": stamp, "check": _check_key(r.check)}
    os.makedirs(os.path.dirname(path), exist_ok=True)
    atomic.atomic_write_text(path, json.dumps(known, indent=1, sort_keys=True) + "\n")


def _previous(known: dict, res):
    """The last outcome for this record under the same check, or None."""
    prev = known.get(res.rec_id)
    if not isinstance(prev, dict) or prev.get("check") != _check_key(res.check):
        return None
    return prev


def _run_pool(root, recs, timeout, jobs, as_json, out):
    """Evaluate every record, `jobs` at a time; results in SELECTION order.

    The contract serial execution had, kept under concurrency: every command is
    echoed BEFORE it starts, each under its own timeout. With more than one job
    the echo carries the record id, because lines from different checks now
    interleave and `$ <cmd>` alone no longer says whose it is; outcome lines
    print as checks finish, each naming its record as before.
    """
    import threading
    lock = threading.Lock()

    def say(line):
        with lock:
            print(line, file=out, flush=True)

    def one(rec):
        check = str(rec.meta.get("check", "")).strip()
        if check and not as_json:
            say(f"$ {check}" if jobs == 1 else f"{rec.id}  $ {check}")
        res = evaluate(root, rec, timeout)
        if not as_json:
            say(_outcome_line(res))
        return res

    if jobs == 1:
        return [one(rec) for rec in recs]
    from concurrent.futures import ThreadPoolExecutor
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        return list(pool.map(one, recs))


def _outcome_line(res) -> str:
    line = f"{res.rec_id}  {res.outcome}"
    if res.outcome in ("REOPEN", "UNEVALUABLE") and res.output:
        line += "\n    " + res.output.replace("\n", "\n    ")
    return line


def run(store, ids, *, all_: bool, changed: str | None, print_only: bool,
        timeout: float, as_json: bool, jobs: int = 1, history: bool = True,
        reuse_identical: bool = False, out=sys.stdout, err=sys.stderr) -> int:
    try:
        recs = select(store, ids, all_, changed)
    except ValueError as exc:
        print(f"reg verify: {exc}", file=err)
        return EXIT_USAGE
    if not recs:
        print("reg verify: no record selected"
              + (f" (nothing anchored changed since {changed})" if changed else ""),
              file=out)
        return EXIT_OK
    enabled = store.config.verify_mode == "enabled"
    if print_only or not enabled:
        for rec in recs:
            check = str(rec.meta.get("check", "")).strip()
            print(f"{rec.id}  {'$ ' + check if check else 'NO-CHECK'}", file=out)
        # ONE notice line, in both cases, worded for the cause. A listing with
        # no notice reads as a run in which every check passed silently -- which
        # is the reading this whole command exists to make impossible. The flag
        # wins where both hold: a caller who passed --print-only asked for this
        # output, and telling them about a config key they did not consult
        # answers a question they did not ask.
        if print_only:
            print("reg verify: printed, not run (--print-only)", file=out)
        else:
            print("reg verify: printed, not run -- set `verify: enabled` in .reg/config "
                  "to execute checks in this repository", file=out)
        return EXIT_OK
    # The echo is the whole reason this is conspicuous: a reader of the
    # terminal sees what ran BEFORE it ran. It is suppressed only under --json,
    # where the caller asked for one parseable document and interleaved prose
    # would make it two.
    # Group before dispatch so even simultaneous workers run a shared
    # command once. Keep history and output keyed by the original records.
    unique = []
    first = {}
    indices = []
    for rec in recs:
        command = str(rec.meta.get("check", "")).strip()
        if reuse_identical and command and command in first:
            indices.append(first[command])
        else:
            first[command] = len(unique)
            indices.append(len(unique))
            unique.append(rec)
    measured = _run_pool(store.root, unique, timeout, jobs, as_json, out)
    results = []
    for rec, index in zip(recs, indices):
        result = measured[index]
        if rec is not unique[index]:
            if not as_json:
                print(f"{rec.id}  {result.outcome} (reused {result.rec_id})", file=out)
            result = replace(result, rec_id=rec.id)
        results.append(result)

    # "Reopened" says the condition holds; only a comparison can say it is NEW,
    # which is the one thing a weekly run is for (TODO-0437).
    hpath = history_path(store.root) if history else None
    known = load_history(hpath) if isinstance(hpath, str) and os.path.isabs(hpath) else {}
    prevs = [_previous(known, r) for r in results]
    changed_ = [(r, p) for r, p in zip(results, prevs)
                if p is not None and p.get("outcome") != r.outcome]
    if as_json:
        # `output` is in the document, not only on the terminal. The echo and
        # the indented tail are both suppressed under --json, so without it a
        # --json caller reads a REOPEN with no evidence of WHY -- the outcome
        # word alone, which is the half a human would never have accepted.
        print(json.dumps([{"id": r.rec_id, "outcome": r.outcome, "check": r.check,
                           "exit": r.exit_code, "seconds": round(r.seconds, 2),
                           "output": r.output,
                           "previous": ({"outcome": p["outcome"], "at": p.get("at")}
                                        if p else None)}
                          for r, p in zip(results, prevs)], indent=2), file=out)
    elif history:
        if not (isinstance(hpath, str) and os.path.isabs(hpath)):
            print(f"reg verify: no history kept -- {hpath}", file=err)
        elif not known:
            print("reg verify: first run with history here; the next one can say what changed",
                  file=out)
        else:
            for r, p in changed_:
                print(f"changed: {r.rec_id}  {p['outcome']} -> {r.outcome}  "
                      f"(last run {p.get('at', '?')})", file=out)
            if not changed_:
                print("reg verify: no outcome changed since the last run", file=out)
    if history and isinstance(hpath, str) and os.path.isabs(hpath):
        try:
            save_history(hpath, known, results,
                         time.strftime("%Y-%m-%dT%H:%M:%S", time.localtime()))
        except OSError as exc:
            print(f"reg verify: could not record this run ({exc})", file=err)
    # REOPEN outranks UNEVALUABLE: a falsifier that fired is a fact about the
    # repository, and a broken check elsewhere must not hide it behind a
    # different exit code.
    if any(r.outcome == "REOPEN" for r in results):
        return EXIT_REOPEN
    if any(r.outcome == "UNEVALUABLE" for r in results):
        return EXIT_UNEVALUABLE
    return EXIT_OK


# ---------------------------------------------------------------------------
# migration: a falsifier that is half claim and half command
# ---------------------------------------------------------------------------

#: What a bare command's `reopen_when` becomes. A true sentence rather than an
#: invented falsifier: the record never said what would falsify it, only how to
#: measure, and writing a claim on its author's behalf would put words nobody
#: wrote into the field the hook delivers. A human sharpens it later.
BARE_PROSE = "The check exits 0."


@dataclass
class MigItem:
    rec: object
    kind: str        # "split" | "bare-command"
    prose: str
    check: str


def _split_at_marker(text: str):
    """(before, after) at the EARLIEST check marker, or None if there is none.

    The marker is located case-INSENSITIVELY and the ORIGINAL text is cut at
    that index, because `lint.falsifier_carries_command` -- the function that
    decides a record is a candidate at all -- matches that way. A
    case-sensitive `text.split(marker, 1)` here would find no marker in eight of
    this repository's records that lint says have one, and they would migrate as
    bare commands: the whole sentence swallowed into `check` and the claim lost.

    Earliest wins when two markers occur, for the same reason a sentence is cut
    once: the first marker is where the prose stopped being a claim.
    """
    from . import lint as lint_mod
    lowered = text.lower()
    best = None
    for marker in lint_mod.CHECK_MARKERS:
        idx = lowered.find(marker.lower())
        if idx >= 0 and (best is None or idx < best[0]):
            best = (idx, len(marker))
    if best is None:
        return None
    idx, width = best
    return text[:idx], text[idx + width:]


def migrate_plan(store) -> list[MigItem]:
    """Every record whose reopen_when carries a command, and how it would split.

    Reads only. A record that already has a `check` is skipped rather than
    re-split -- the split has happened, and its prose half is now a human's
    wording, not this function's.
    """
    from . import lint as lint_mod
    items: list[MigItem] = []
    for rec in store.records:
        if rec.meta.get("check"):
            continue
        text = str(rec.meta.get("reopen_when", "")).strip()
        if not text or not lint_mod.falsifier_carries_command(text):
            continue
        halves = _split_at_marker(text)
        if halves is None:
            items.append(MigItem(rec, "bare-command", BARE_PROSE, text.strip('"')))
            continue
        prose = halves[0].strip().rstrip(" -\u2014:")
        cmd = halves[1].strip().strip("`").strip()
        # A split whose prose half is empty is not a split: the sentence WAS
        # "Check with: <cmd>", so there is no claim to keep, and emitting an
        # empty `reopen_when` would trade a lint warning for a lint error.
        items.append(MigItem(rec, "split", prose, cmd) if prose
                     else MigItem(rec, "bare-command", BARE_PROSE, cmd))
    return items


def migrate_apply(store, items: list[MigItem]) -> list[str]:
    """Write each item's split back; returns the paths written.

    Through `store.write(..., overwrite=True)` -- the path `compact.apply` uses
    -- so every rewritten record is rendered and parsed back before it reaches
    disk (ADR-0149). The body is not touched: the argument a record makes is not
    this function's to edit.
    """
    written = []
    for it in items:
        it.rec.meta["reopen_when"] = it.prose
        it.rec.meta["check"] = it.check
        store.write(it.rec, overwrite=True)
        written.append(it.rec.path)
    return written


def migrate(store, *, apply_: bool, out=sys.stdout) -> int:
    """The worklist, and only with `apply_` the writes. Never runs a check."""
    items = migrate_plan(store)
    for it in items:
        print(f"{it.rec.id}  {it.kind:<12}  reopen_when: {it.prose} | check: {it.check}",
              file=out)
    if not items:
        print("nothing to migrate", file=out)
        return EXIT_OK
    # Report by default. The marker is a guess about where a sentence ends, and
    # a reader has to see all of them before any of them is written -- the same
    # reason `reg compact` reports and `--apply` writes.
    if not apply_:
        print(f"{len(items)} record(s) to migrate; --apply writes them", file=out)
        return EXIT_OK
    written = migrate_apply(store, items)
    print(f"{len(written)} record(s) rewritten", file=out)
    return EXIT_OK
