#!/usr/bin/env python3
"""lint.py -- the structural checks, and the self-test that proves they can fail.

Two severities, and the split is the whole design:

* ``error`` -- structural, ZERO false positives possible. A duplicate id either
  exists or does not. These are safe to block a commit on, and blocking is safe
  precisely because there is nothing to argue with.

* ``warn`` -- heuristic. Reported, counted, never blocking. A check with an
  irreducible false-positive rate that BLOCKS teaches a suppression; the
  suppression becomes reflex; from then on the gate is decoration *and* believed
  to be working. That is strictly worse than not having it.

On the canonical failure this tool exists to prevent
----------------------------------------------------
A record marked FIXED once carried, in its body, an unfixed item about a
different file. Nothing could find the open half, and it was re-discovered from
scratch fifteen days later at full cost.

The primary fix is the SCHEMA, not this module: one record is one file with one
``disposition``, so a second item has nowhere to live but its own record with its
own disposition. It is not expressible any more.

``unanchored-body-path`` below is the *migration* guard for legacy fused records
that predate the schema -- and it is a WARNING, because "the body mentions a path
the record does not cover" has real innocent cases ("see also ``EXECUTION.md``").
Claiming zero-FP for it would be exactly the overreach the severity split exists
to prevent.
"""
from __future__ import annotations

import os
import re
import shlex
from dataclasses import dataclass

from . import anchors
from . import budget as budget_mod
from . import record as record_mod
# `store` imports anchors, atomic, frontmatter, langset and record -- never
# lint -- so this is acyclic, and it is a top-level import rather than a local
# one because `tools_enabled` is consulted on every lint run. It is also the
# module whose Store this function is handed, so the dependency already exists
# in fact; naming it removes the second, inline spelling of its guard.
from . import store as store_mod
from . import tombstones as tombstones_mod

__all__ = ["Finding", "RULES", "ACKS_PATH", "lint", "load_acks", "self_test", "summarise_warnings",
           "SUMMARY_SAMPLE", "ERROR", "WARN"]

ERROR = "error"
WARN = "warn"

RULES: dict[str, tuple[str, str]] = {
    "parse-error":           (ERROR, "record frontmatter, or a .reg/tools line, is unreadable"),
    "missing-field":         (ERROR, "a required field is absent or empty"),
    "missing-disposition":   (ERROR, "disposition is required and has no default"),
    "unknown-kind":          (ERROR, f"kind is not one of the {len(record_mod.KINDS)} kinds"),
    "unknown-disposition":   (ERROR, "disposition is not valid for this kind"),
    "missing-falsifier":     (ERROR, "a kept or closed record must say what would reopen it"),
    "no-anchor":             (ERROR, "a record needs at least one affects glob"),
    "affects-not-list":      (ERROR, "affects must be a list"),
    "bad-date":              (ERROR, "created, updated or since is not YYYY-MM-DD"),
    "bad-id":                (ERROR, "id is not PREFIX-NNNN"),
    "prefix-mismatch":       (ERROR, "id prefix disagrees with kind"),
    "orphan-gloss":          (ERROR, "pattern_gloss without a pattern"),
    "missing-gloss":         (ERROR, "pattern without a one-line gloss"),
    "duplicate-id":          (ERROR, "two records share a number; the counter is repo-wide"),
    "dangling-glob":         (ERROR, "an affects glob matches no extant path"),
    "dangling-marker":       (ERROR, "an @reg marker names no record"),
    "dangling-reference":    (ERROR, "a record cites a record id that exists nowhere"),
    "supersede-self":        (ERROR, "a record supersedes itself"),
    "supersede-target-kind": (ERROR, "superseded_by names a record that is not a decision"),
    "supersede-asymmetric":  (ERROR, "a supersession is written on one record only"),
    "supersede-cycle":       (ERROR, "following superseded_by returns to where it started"),
    "supersede-removed":     (ERROR, "superseded_by names a removed record"),
    "tombstone-unreadable":  (ERROR, "a .reg/tombstones line cannot be read"),
    "tombstone-collision":   (ERROR, "a live record holds an id .reg/tombstones says was removed"),
    "tombstone-duplicate":   (WARN,  "a record has more than one line in .reg/tombstones"),
    "bad-symbol":            (ERROR, "a symbols anchor does not resolve"),
    "excluded-anchor":       (ERROR, "an anchor enters a directory excluded from inspection"),
    "wrong-dir":             (ERROR, "record is filed in the directory of another kind"),
    "filename-mismatch":     (ERROR, "filename id disagrees with the id field"),
    "symlink-anchor":        (WARN,  "a literal anchor names a symlink; retrieval resolves it to the target"),
    "stale-prefix":          (WARN,  "an @reg marker uses a prefix the record no longer has"),
    "unanchored-body-path":  (WARN,  "body names a repo path no affects glob covers"),
    "body-placeholder":      (WARN,  "the body still opens with reg's placeholder line above text of its own"),
    "command-in-falsifier":  (WARN,  "reopen_when carries a command; move it to check: and keep the claim"),
    "long-check":            (WARN,  "check is over the field budget; put it in a script under .reg/checks/"),
    "prose-in-check":        (WARN,  "check reads as a sentence; a runner cannot tell prose from a predicate"),
    "field-too-long":        (WARN,  "a prose frontmatter field is over the retrieval budget"),
    "field-too-long-new":    (ERROR, "a prose field newly over the retrieval budget (not in .reg/budget-baseline)"),
    "stale-baseline":        (WARN,  "a budget-baseline entry no longer names an over-budget field"),
    "body-too-long":         (WARN,  "a record body is over body_budget words"),
    "body-too-long-new":     (WARN,  "a record body newly over body_budget words (not in .reg/budget-baseline)"),
    "bad-ack":               (WARN,  "a .reg/lint-acks line acknowledges nothing: no reason, an error "
                                     "rule, or no finding it matches"),
    "unknown-area":          (ERROR, "area is not one the repository lists under areas:"),
    "missing-area":          (WARN,  "an open record has no area, in a repository that lists areas:"),
    "import-incomplete":     (WARN,  "an imported record is not yet anchored or falsified; "
                                     "remove `imported:` when triaged"),
}


#: The words a falsifier written as a COMMAND begins with, and the markers a
#: falsifier written as "claim, then command" separates the two halves with.
#: Both are consumed by `reg verify --migrate`, which is why they live here as
#: constants rather than inline in the rule: the rule that reports the shape and
#: the migration that fixes it must agree on what the shape IS, or a record the
#: linter keeps warning about is one the migration keeps skipping.
COMMAND_WORDS = ("test", "grep", "rg", "bash", "sh", "python3", "git", "ls", "find",
                 "awk", "sed", "stat", "curl", "systemctl", "reg", "[[", "!", "$(")
CHECK_MARKERS = ("Check with:", "Check:", "Runnable:")


def falsifier_carries_command(text: str) -> bool:
    """True when a reopen_when is, or ends in, a command rather than a claim.

    The MARKERS are matched case-INSENSITIVELY, and that is not cosmetic. A
    falsifier ending "-- check with: curl -s ..." or "(check: reg import <dir>
    --dry-run on it)" is the same shape as one that capitalises the word, and a
    case-sensitive match reported 103 of this repository's 111 such records:
    the eight it missed would have survived the migration that clears the rule
    AND been invisible to the rule afterwards, which is a silent residue rather
    than a smaller one. Anything reusing this to SPLIT a falsifier -- `reg
    verify --migrate` -- has to locate the marker the same way, or it will find
    no marker in a record this said had one.

    The HEAD-word test stays case-sensitive: `Test` and `Find` open ordinary
    English sentences, and lowercasing the head would report every falsifier
    beginning "Find a second consumer ..." as a command.
    """
    # `or [""]` is load-bearing, not defensive noise: a field that is ONLY
    # quote characters strips to the empty string, whose split is the empty
    # list, and `[0]` on it raised IndexError -- inside `reg lint`, which is
    # the BLOCKING pre-commit gate. A malformed record therefore took the gate
    # down with a traceback instead of being reported as a finding.
    words = text.strip().strip('"').split()
    head = (words or [""])[0]
    lowered = text.lower()
    if any(m.lower() in lowered for m in CHECK_MARKERS):
        return True
    if head not in COMMAND_WORDS:
        return False
    return head not in SUBJECT_WORDS or _argument_shaped(words[1:])


#: Command words that are also the ordinary SUBJECT of a claim. `reg` is on
#: COMMAND_WORDS for `reg import <dir> --dry-run`, and is the subject of every
#: record about this tool: "reg new stops allocating from refs" is a claim with
#: the same head word (TODO-0308). For these a head word alone decides nothing;
#: the rest of the text has to look like arguments. Kept out of COMMAND_WORDS
#: itself so `verify --migrate`, which reads that tuple through this function,
#: agrees with the rule about which records have the shape.
SUBJECT_WORDS = ("reg",)

_SHELL_OPERATORS = ("|", "&&", "||", ";", ">", "$(", "`")


def _argument_shaped(rest: list[str]) -> bool:
    """True when the words after a subject-word head read as a command line.

    A flag (`--dry-run`), a placeholder (`<dir>`), a path (`src/x.py`) or a
    shell operator is something prose does not contain; a bare `reg lint` -- at
    most one word after the head -- is a command with nothing left to be a claim.
    """
    if len(rest) <= 1:
        return True
    return any(w.startswith(("-", "<")) or "/" in w or any(op in w for op in _SHELL_OPERATORS)
               for w in rest)


#: A `<word>` placeholder, as prose writes one: not preceded by `<` (so not a
#: here-string or heredoc) and not followed by `>` (so not an append).
_PLACEHOLDER = re.compile(r"(?<![<\w])<[A-Za-z][\w-]*>(?!>)")


def check_reads_as_prose(text: str) -> bool:
    """True when a `check` is a sentence rather than a command.

    The converse of `falsifier_carries_command`, and it matters more than that
    rule does: prose in a reopen_when costs budget, prose in a check costs the
    ANSWER. Handed to bash, "run 03_uninstall.sh --list and compare the rows."
    does not reliably fail with 127 -- the first word is a real command, the
    trailing words become its arguments, and the argument parser's usage error
    exits 1, which the runner reads as HOLDS. Six of this repository's checks
    had that shape on 2026-09-24 and all six reported HOLDS; one of them ran
    `03_uninstall.sh --clean` to get there (TODO-0316).

    Two shapes, both nearly absent from real command lines: text ending in a
    sentence's full stop, and an UNQUOTED `<placeholder>` -- quoted, it is a
    grep pattern and means what it says.
    """
    body = text.strip()
    if len(body) >= 2 and body[0] == body[-1] and body[0] in "\"'":
        body = body[1:-1].strip()
    if re.search(r"[A-Za-z0-9)]\.$", body):
        return True
    unquoted, quote = [], None
    for ch in body:
        if quote:
            if ch == quote:
                quote = None
        elif ch in "\"'":
            quote = ch
        else:
            unquoted.append(ch)
    return bool(_PLACEHOLDER.search("".join(unquoted)))


@dataclass
class Finding:
    rule: str
    severity: str
    path: str
    message: str
    line: int | None = None
    #: The reason this warning was accepted, or None. Set only by `lint()`'s
    #: last pass, from `.reg/lint-acks` or the budget baseline; an acknowledged
    #: finding is still RETURNED -- `--json` carries it -- and only the report
    #: stops printing it one by one.
    ack: str | None = None

    def format(self) -> str:
        loc = f"{self.path}:{self.line}" if self.line else self.path
        return f"{self.severity:5s} {self.rule:22s} {loc}: {self.message}"


_BACKTICK_RE = re.compile(r"`([^`\n]{2,120})`")
_PATHISH_RE = re.compile(r"^[A-Za-z0-9_./*+-]+$")


def _body_paths(body: str, skip_dirs=None) -> list[str]:
    """Backticked tokens in the body that look like repo paths.

    Only backticked ones, deliberately: prose naming a file without markup is
    not a claim about it, and widening this is how a warning becomes noise.
    """
    out = []
    for m in _BACKTICK_RE.finditer(body):
        tok = m.group(1).strip()
        if "/" not in tok or not _PATHISH_RE.match(tok):
            continue
        # Absolute paths are outside the repo and cannot be anchored: `/tmp`,
        # `/dev/tty`, `/usr/bin`. So is anything under a directory the walk
        # deliberately skips -- `.git/hooks/pre-commit` above all, which several
        # records legitimately discuss. Asking for an anchor that cannot exist is
        # impossible advice, and impossible advice is exactly what teaches people
        # to stop reading warnings.
        if tok.startswith("/"):
            continue
        rel = anchors.norm_rel(tok)
        if anchors.path_is_skipped(rel, skip_dirs, include_leaf=rel.endswith("/"),
                                   for_anchor=True):
            continue
        out.append(rel)
    return out


# A record id CITED in prose: ADR-0196, FLBK-0197. Built from the live prefix
# table so adding a kind cannot quietly leave this regex behind.
#
# The LIVE prefixes, deliberately, and not `record.ID_PREFIX`: the generic
# `[A-Z]{3,4}` half of the id grammar also describes `UTF-8`, `ISO-9001` and
# `SHA-256`, so every record whose prose named one would report a
# `dangling-reference` -- an ERROR, on text that cites nothing.
#
# The NUMBER half is `MINTED_ID_NUMBER`, not `ID_NUMBER`, for the same reason
# in the other direction: `ID_NUMBER` is `\d{1,6}` because a human may TYPE
# `reg show 12`, but nothing was ever minted as `ADR-00`, so a citation carries
# the padded four-to-six-digit form. With the loose number this regex ate
# `ADR-00` out of the middle of the specimen `ADR-00nn` and out of
# `grep -oE 'ADR-00(0[1-9]|...)'`, and reported the record as citing 00.
#
# Both boundaries are `[A-Za-z0-9_]`, and the symmetry is the point: a trailing
# `(?![0-9])` alone let `ADR-0012abc` cite ADR-0012. A trailing `-` is NOT a
# boundary violation -- `ADR-0012-slug` is the filename form, and naming a
# record's file in prose is citing it.
_REF_RE = re.compile(
    r"(?<![A-Za-z0-9_])(?:%s)-%s(?![A-Za-z0-9_])"
    % ("|".join(sorted(record_mod.PREFIXES)), record_mod.MINTED_ID_NUMBER)
)
# Fenced blocks first, then inline spans: a ``` block can contain backticks.
# Both fence characters: a `~~~` block is as much code as a ``` one, and
# missing it was an error-severity false positive (see `_INDENTED_RE`).
_CODE_RE = re.compile(r"```.*?```|~~~.*?~~~|``[^\n]*?``|`[^`\n]*`", re.S)
# Markdown's OTHER code form. A record quoting a command or a lint message
# indents it four spaces, and ids inside one are being SHOWN, not cited -- this
# rule's own record quotes its own diagnostic that way. Missing this shape was
# a real false positive on an error-severity rule, which is the one kind of
# defect that teaches people to suppress a check.
_INDENTED_RE = re.compile(r"^(?: {4,}|\t).*$", re.M)


def code_ranges(text: str) -> list[tuple[int, int]]:
    """The (start, end) offsets of every code shape `_prose_refs` skips."""
    return [m.span() for rx in (_CODE_RE, _INDENTED_RE) for m in rx.finditer(text)]


def _prose_refs(text: str) -> list[str]:
    """Record ids cited in prose. Code-formatted ones are deliberately skipped.

    Backticks mark a SPECIMEN -- a token discussed as a string rather than
    followed as a pointer. `_body_paths` above reads backticks the opposite
    way, and the asymmetry is real rather than an oversight: a bare filename
    in a sentence is loose talk, whereas a bare record id in a sentence is
    already the citation form ("Read FLBK-0197 before trimming either line").

    Skipping a shape can only ever LOSE a finding, never invent one, so when
    the two readings compete the quiet one is correct for an error.
    """
    return _REF_RE.findall(_INDENTED_RE.sub(" ", _CODE_RE.sub(" ", text)))


def record_citations(rec, body: str, *, structural: bool = True) -> list[str]:
    """The distinct record ids `rec` cites, in order of first appearance.

    The one definition of "cites", shared by `dangling-reference` and
    `reg refs` (TODO-0432) so the two can never disagree about it. Every
    string field plus the body -- except `check`, which is the one field that
    is CODE: `grep -c ADR-0999 f` holds an id that is a literal to match, not a
    record to follow. `legacy_id` is excluded too: it is PROVENANCE, the number
    a source carried before `reg import` reassigned it, and it exists precisely
    because that number now belongs to another record. A record naming itself
    is not a citation.

    `structural=False` also drops `superseded_by`. Lint wants it -- a successor
    that names no record is exactly a dangling reference -- but `reg refs`
    shows supersession as a chain of its own, and counting the one half that is
    a string (`supersedes` is a list) would make the relation look one-sided.
    """
    skip = ("check", "legacy_id") if structural else ("check", "legacy_id", "superseded_by")
    prose = "\n".join(
        [v for k, v in rec.meta.items() if isinstance(v, str) and k not in skip]
        + [body])
    return [r for r in dict.fromkeys(_prose_refs(prose)) if r != rec.id]


def lint(store, *, check_markers: bool = True) -> list[Finding]:
    """Run every rule. Returns findings, most severe first within file order."""
    findings: list[Finding] = []
    # Walked once and threaded through: every glob check and the marker scan
    # need the same listing, and re-deriving it per glob is what made this slow.
    #
    # ONE walk, TWO listings. `tree_files` answers "is this path there", so it
    # is the unfiltered one; `scan_files` answers "which files do we open", and
    # is derived from it by a predicate rather than by a second `os.walk` --
    # the walk is the expensive half, and a second one would trade this rule's
    # correctness back for the runtime it was bought with.
    skip_dirs = store.config.skip_dirs
    root = store.root
    tree_files = list(anchors.iter_repo_files(root, skip_dirs, for_scan=False))
    scan_files = [rel for rel in tree_files if anchors.is_scannable(root, rel)]
    # Every id that EXISTS, for citation checking. Exact ids, not numbers: a
    # citation is followed by a human, so `ADR-0176` resolving to `ASMP-0176`
    # would point them at an unrelated record rather than tell them it is gone.
    ids = {r.id for r in store.records if r.id}
    # Retired records, by exact id for the same reason.
    tomb_ids = {t.id for t in store.tombstones}

    for err in store.errors:
        findings.append(Finding("parse-error", ERROR, err.path, err.message))
    for line_no, msg in store.tombstone_errors:
        findings.append(Finding("tombstone-unreadable", ERROR,
                                tombstones_mod.TOMBSTONES_PATH, msg, line_no or None))
    # By NUMBER, as allocation counts: a live FLBK-0003 beside a tombstoned
    # ADR-0003 is the reissue the tombstone exists to prevent.
    live_numbers = {r.number: r for r in store.records}
    tomb_seen: set[str] = set()
    for t in store.tombstones:
        if t.id in tomb_seen:
            findings.append(Finding(
                "tombstone-duplicate", WARN, tombstones_mod.TOMBSTONES_PATH,
                f"{t.id} has more than one line; delete the extra one"))
        tomb_seen.add(t.id)
        live = live_numbers.get(t.number)
        if live and live.id == t.id and anchors.norm_rel(live.path) == t.path:
            findings.append(Finding(
                "tombstone-collision", ERROR, live.path,
                f"{t.id} is tombstoned but its file is still here: a retire was "
                f"interrupted; run `reg retire {t.id}` again to finish it"))
            continue
        if t.number in live_numbers:
            findings.append(Finding(
                "tombstone-collision", ERROR, live_numbers[t.number].path,
                f"{live_numbers[t.number].id} holds number {t.number:04d}, which "
                f"{tombstones_mod.TOMBSTONES_PATH} says {t.id} gave up on {t.removed}; "
                "run `reg renumber` on the live record, or remove the stale tombstone line"))

    # -- per-record shape, routing, anchors ------------------------------
    for rec in store.records:
        problems = rec.validate()
        if rec.meta.get("imported"):
            # An imported record has not been through triage; the two facts a
            # human must supply -- anchors and a falsifier -- fold into one
            # warning until `imported:` is removed. Nothing else is softened.
            #
            # Three findings, not two: the frontmatter subset has no empty-list
            # spelling, so a record with no anchors OMITS `affects` rather than
            # writing `affects: []`, and that is `missing-field` as well as
            # `no-anchor`. Softening one and leaving the other would make the
            # import a blocking error anyway, which is the whole thing this
            # exists to avoid -- an adopting repository must not have its first
            # commit refused by prose it inherited.
            soft = [(r, m) for r, m in problems
                    if r in ("no-anchor", "missing-falsifier")
                    or (r == "missing-field" and "'affects'" in m)]
            if soft:
                problems = [p for p in problems if p not in soft]
                findings.append(Finding(
                    "import-incomplete", WARN, rec.path,
                    "imported record still needs: " + "; ".join(m for _, m in soft)
                    + " -- anchor it, give it a reopen_when, then remove `imported:`"))
        for rule, message in problems:
            sev = RULES.get(rule, (ERROR, ""))[0]
            findings.append(Finding(rule, sev, rec.path, message))

        # -- the area of work ----------------------------------------------
        # Only where the repository lists areas, so an upgrade says nothing new
        # to one that does not. A closed record is held to the list but owes no
        # area, and neither does an import nobody has triaged.
        areas = store.config.areas
        area = str(rec.meta.get("area", "")).strip()
        if areas and area and area not in areas:
            findings.append(Finding(
                "unknown-area", ERROR, rec.path,
                f"area {area!r} is not one of {', '.join(areas)}; give it one with "
                f"`reg set {rec.id} --area NAME`, or list it under `areas:` in "
                f"{store_mod.CONFIG_PATH}"))
        elif areas and not area and rec.is_open and not rec.meta.get("imported"):
            findings.append(Finding(
                "missing-area", WARN, rec.path,
                f"open and without an area; give it one with `reg set {rec.id} --area NAME` "
                f"({', '.join(areas)})"))

        # -- the falsifier/check split ------------------------------------
        # Both WARN, and both advisory for the same reason: "this sentence is
        # really a command" is a judgement, and a wrong block on a judgement is
        # what teaches a suppression. `command-in-falsifier` says the retrieval
        # budget is being spent on text a reader cannot execute from a prompt;
        # `long-check` says the opposite trade has been made too far the other
        # way -- a check long enough to be a program belongs in a file, where it
        # can be read, diffed and run on its own.
        falsifier = rec.meta.get("reopen_when")
        if falsifier and falsifier_carries_command(str(falsifier)):
            findings.append(Finding(
                "command-in-falsifier", WARN, rec.path,
                "reopen_when carries a command -- move it to `check:` and leave "
                "reopen_when the claim it decides; the hook injects the claim on "
                "every prompt that touches an anchored file and never the command"))
        # NOT a `field_budget_fields` member, deliberately: `field-too-long-new`
        # is an ERROR, and a check is not prose competing for the retrieval
        # budget -- it is never injected at all. So the length is worth saying
        # and never worth blocking.
        check = str(rec.meta.get("check", ""))
        if store.config.field_budget and len(check) > store.config.field_budget:
            findings.append(Finding(
                "long-check", WARN, rec.path,
                f"check is {len(check)} chars, over the {store.config.field_budget}-char "
                f"field budget -- put it in a script under .reg/checks/ and make "
                f"check the path to it"))
        if check and check_reads_as_prose(check):
            findings.append(Finding(
                "prose-in-check", WARN, rec.path,
                "check reads as a sentence, not a command -- bash may exit 1 on its "
                "usage error and verify would report HOLDS; write a predicate, or "
                "drop `check` and put the by-hand steps in the body"))

        if rec.kind is not None:
            want_dir = anchors.norm_rel(store.config.dir_for_kind(rec.kind_name))
            got_dir = anchors.norm_rel(os.path.dirname(rec.path))
            if want_dir and got_dir and got_dir != want_dir:
                findings.append(Finding(
                    "wrong-dir", ERROR, rec.path,
                    f"kind {rec.kind_name!r} belongs in {want_dir}/, found in {got_dir}/",
                ))

        # `FILENAME_ID_RE`, not `split("-")`. The split needed a SECOND dash to
        # have an id to read, so `FLBK-0009.md` -- a record renamed by hand,
        # slug and all -- was skipped by the one check that would have caught
        # the renumber. The recogniser reads the leading id and nothing else,
        # so a name with one dash, three dashes or none is answered the same way.
        name_match = record_mod.FILENAME_ID_RE.match(os.path.basename(rec.path))
        parsed_name = record_mod.parse_id(name_match.group(1)) if name_match else None
        if parsed_name and rec.id and f"{parsed_name[0]}-{parsed_name[1]:04d}" != rec.id:
            findings.append(Finding(
                "filename-mismatch", ERROR, rec.path,
                f"filename says {parsed_name[0]}-{parsed_name[1]:04d}, id field says {rec.id}",
            ))

        for glob in rec.affects:
            glob = glob.strip()
            if not glob:
                continue
            excluded = anchors.skipped_dir_in_path(glob, skip_dirs, for_anchor=True)
            if excluded:
                findings.append(Finding(
                    "excluded-anchor", ERROR, rec.path,
                    f"affects glob {glob!r} enters excluded directory {excluded!r}",
                ))
                continue
            # Matched in its normalised spelling, but reported in the one the
            # author wrote. A glob that hits ONLY after normalisation is still
            # an error -- retrieval matches the raw string, so `./src/a.py`
            # governs nothing -- but it is a different error from an anchor to
            # a deleted file, and the two need opposite fixes. Saying "matches
            # no extant path" about a file sitting right there sends the author
            # looking for a move that never happened.
            normal = _normalise_glob(glob)
            if not _glob_hits_anything(root, normal, tree_files):
                # A directory gets its own reason, and NOT the spelling hint:
                # `docs/adr/` normalises to `docs/adr`, which is just as inert,
                # so advising that spelling would send the author to a clean
                # anchor that governs nothing. Name the fix that works instead.
                if _names_a_directory(root, normal):
                    # The hint goes through `_normalise_glob` too, or the root
                    # anchor `.` is advised as `./**` -- a spelling this very
                    # rule strips back to `**` and then rejects on the next run
                    # for the "write it as" reason. Advice the linter would
                    # refuse is worse than no advice.
                    detail = (f"names a directory, and a glob matches files -- "
                              f"write it as {_normalise_glob(normal + '/**')!r}")
                else:
                    detail = "matches no extant path"
                findings.append(Finding(
                    "dangling-glob", ERROR, rec.path,
                    f"affects glob {glob!r} {detail}",
                ))
                continue
            if normal != glob:
                findings.append(Finding(
                    "dangling-glob", ERROR, rec.path,
                    f"affects glob {glob!r} -- write it as {normal!r}",
                ))
            # The anchor exists -- and may still govern nothing, for the one
            # reason existence cannot see. EXISTENCE reads the raw name
            # (`lexists`, so a symlink is a path that is there); RETRIEVAL
            # canonicalises on every path -- `query --file`, `reg hook`,
            # `repo_rel` -- so it realpaths the link and then looks up records
            # anchored to the TARGET's spelling. A literal anchor on the link
            # is therefore well formed, present, and listed under neither name.
            #
            # WARN, not ERROR: the anchor is not wrong, only spelled in the half
            # retrieval cannot see, and making this blocking would put the gate
            # back on a path that is demonstrably there -- exactly the failure
            # the existence/scan split removed. Warning also carries the fix,
            # which silence would not.
            #
            # LITERALS ONLY. A glob with metacharacters is matched against the
            # tree listing rather than resolved, so it has no single target to
            # name, and it hits the link's own path as readily as any other --
            # `src/link*.py` is a correct anchor with nothing to advise.
            #
            # The LEAF, or any directory on the way to it: `alias/f.py` under
            # `alias -> real` exists, and retrieval realpaths it to
            # `real/f.py` exactly as it does the leaf link. Same gap, same
            # warning; the component named is the one that is the link.
            if not any(ch in normal for ch in _GLOB_META):
                link = next((p for p in _prefixes(normal)
                             if os.path.islink(os.path.join(root, p))), None)
                if link is not None:
                    target = anchors.repo_rel(root, os.path.join(root, normal))
                    detail = (f"retrieval resolves it to {target!r} -- anchor that"
                              if target is not None
                              else "it resolves outside this repository")
                    what = ("is a symlink" if link == normal
                            else f"passes through symlink {link!r}")
                    findings.append(Finding(
                        "symlink-anchor", WARN, rec.path,
                        f"affects glob {glob!r} {what}; {detail}",
                    ))

        for sym in rec.symbols:
            if not sym.strip():
                continue
            sym_path = sym.partition("::")[0].strip()
            excluded = anchors.skipped_dir_in_path(sym_path, skip_dirs, for_anchor=True)
            if excluded:
                findings.append(Finding(
                    "excluded-anchor", ERROR, rec.path,
                    f"symbol {sym!r} enters excluded directory {excluded!r}",
                ))
                continue
            ok, detail = anchors.resolve_symbol(root, sym.strip())
            if not ok:
                findings.append(Finding("bad-symbol", ERROR, rec.path,
                                        f"symbol {sym!r}: {detail}"))

        # -- citations to other records ------------------------------
        # A renumber that moves the filename and the `id:` field and leaves the
        # prose behind is SILENT: the record still parses, still anchors, still
        # retrieves -- it just points the reader at a number nothing answers to.
        # That happened to two records at once and nothing here
        # noticed, because `dangling-marker` only ever read `@reg` markers in
        # code, and a record's own prose was the one place never checked.
        #
        # An ERROR, and the code-span skip above is what earns that. Measured
        # over a registry with 38 bare references the split is clean -- all 38
        # resolve, and the single unresolvable id is a specimen in backticks.
        # So the escape is to write what you meant rather than to
        # suppress a check, which is the property this severity needs.
        #
        # Resolution is by EXACT ID, which is where this parts company with
        # `@reg` markers deliberately. A marker resolves by number because the
        # TOOL follows it and the number is the identity, so a re-kind must not
        # break it. A citation is followed by a PERSON, who reads `ADR-0176`
        # and goes looking for an ADR. Resolving that by number lands them on
        # an unrelated ASMP-0176 and reports a warning about a prefix rather
        # than the fact that the thing they were sent to read does not exist. That is the real bug
        # this rule was written for, and by-number resolution downgraded it to
        # a warning nobody acts on.

        # READ ONCE, AND REPORT A BODY THAT WILL NOT READ. `Store.load` parses
        # the header and defers the body, so a fault living past the closing
        # fence -- an undecodable byte, a file deleted or chmod'd since the load
        # -- surfaces HERE rather than as a LoadError up there. It has to become
        # a finding for the same reason a LoadError does: this is the blocking
        # gate, and its two honest answers are "clean" and "here is what is
        # wrong", never a traceback. The other rules still run on this record --
        # its header parsed, so every header rule has an answer -- and `""`
        # is safe for the two rules below precisely BECAUSE the error above it
        # is already an ERROR: an empty body that linted clean would be the
        # silent version of this, which is the worse failure.
        try:
            body = rec.body
        except record_mod.BodyUnreadable as exc:
            findings.append(Finding("parse-error", ERROR, rec.path, exc.message))
            body = ""
        # A body that is ONLY the placeholder is honest -- nobody has written
        # one yet -- and stays quiet. Text below it is the author's, filed
        # under a line inviting someone to write it (TODO-0509).
        line = record_mod.stale_placeholder(body)
        if line:
            findings.append(Finding(
                "body-placeholder", WARN, rec.path,
                f"the body still opens with reg's placeholder line above text of its own; "
                f"`reg set {rec.id} --replace-body {shlex.quote(line)} ''` removes it, "
                f"as does any other `reg set` change",
            ))
        # EVERY string field plus the body -- except `check`, which is the one
        # field that is CODE. `grep -c ADR-0999 f` holds an id that is a
        # literal to match, not a record to follow, and `dangling-reference` is
        # an ERROR: a rule that invents a citation out of a grep pattern is the
        # kind of false positive that teaches people to stop reading it. Prose
        # keeps its own, narrower protection -- `MINTED_ID_NUMBER` is
        # `\d{4,6}`, so a body or a title discussing `ADR-00nn` is still
        # scanned and still not a citation.
        #
        # `legacy_id` is excluded too: it is PROVENANCE, the number a source
        # carried before `reg import` reassigned it. It exists precisely
        # because that number now belongs to another record -- or, the number
        # space being shared across kinds, to no ADR at all (`0001` held by
        # FLBK-0001). Reading it as a citation made every cross-kind collision
        # a blocking error on the adoption commit itself.
        for ref in record_citations(rec, body):
            if ref in ids:
                continue
            # A retired record's id stays citable: the mention is history, and
            # the tombstone says where git still has the text.
            if ref in tomb_ids:
                continue
            # The number may still resolve -- to a DIFFERENT record. Say so,
            # because the two causes need opposite fixes and only the author
            # can tell them apart.
            other = [r for r in store.get(ref) if r.id != ref]
            hint = (f"; {ref.split('-')[1]} is {other[0].id}, so either this "
                    f"record was re-kinded and the prose needs updating, or "
                    f"the number is simply wrong"
                    if other else
                    " -- if that is a specimen rather than a pointer, "
                    "code-format it")
            findings.append(Finding(
                "dangling-reference", ERROR, rec.path,
                f"cites {ref}, which names no record{hint}",
            ))

        covered = rec.affects
        for cand in _body_paths(body, skip_dirs):
            full = os.path.join(root, cand)
            if not os.path.exists(full):
                continue
            # A directory is covered when its contents are: `data/x/**` says
            # everything under data/x, and a body naming `data/x` names that
            # same tree. The glob matcher sees `data/x/` (empty remainder) but
            # not the bare name, and a directory anchor itself is refused by
            # dangling-glob, so without this the author is told to write an
            # anchor lint would then reject.
            probe = cand if not os.path.isdir(full) else cand.rstrip("/") + "/"
            if anchors.record_matches_path(covered, probe):
                continue
            findings.append(Finding(
                "unanchored-body-path", WARN, rec.path,
                f"body names {cand!r}, which no affects glob covers -- if this "
                f"record makes a claim about it, that claim needs its own record",
            ))

    findings.extend(_supersession(store))

    # -- prose budgets: a RATCHET -------------------------------------------
    # Frontmatter is the RETRIEVAL surface: it is what a hook injects, so every
    # character here is spent on every prompt that touches the anchored file,
    # while the body costs nothing until somebody opens the record. An argument
    # belongs in the body, and that is all this rule ever asks for.
    #
    # `field_budget` used to be a warning and nothing else, and 115 of them
    # printed at every commit on this repository, which is how a warning
    # becomes wallpaper. The committed baseline names what was already over
    # when the rule arrived; those still warn, marked acknowledged by
    # `_apply_acks`, so the report counts them in one line instead of printing
    # 93 unchanging ones on every run (TODO-0434). Anything else is an error whose
    # message says who introduced it -- the author who just wrote the field is
    # the one most likely to fix it, and a pile of old ones told them the rule
    # was decorative.
    #
    # `field_budget: 0` is off, and off means SILENT -- checked BEFORE the
    # baseline is read, not after. A zero budget empties `over_budget` while the
    # baseline is still on disk, so a guard placed any later reports the whole
    # baseline as `stale-baseline` and sends the reader to `--write-baseline`,
    # which would delete the grandfathering the disabled rule still depends on.
    # Turning the budget back on would then make every one of those a blocking
    # error. Disabling a rule must not be able to destroy that rule's state.
    if store.config.field_budget:
        baseline = budget_mod.load_baseline(root)
        seen: set[tuple[str, str]] = set()
        for over in budget_mod.over_budget(store):
            seen.add(over.key)
            if over.key in baseline:
                findings.append(Finding(
                    "field-too-long", WARN, over.rec.path,
                    f"{over.field} is {over.length} chars, over the {over.budget}-char retrieval "
                    f"budget -- frontmatter is injected on every prompt that touches "
                    f"an anchored file, so move the argument into the body and leave "
                    f"{over.field} as the short form a reader acts on"))
            else:
                findings.append(Finding(
                    "field-too-long-new", ERROR, over.rec.path,
                    f"{over.field} is {over.length} chars, over the {over.budget}-char retrieval "
                    f"budget; this commit introduced it: shorten it, or move the argument into "
                    f"the body (reg compact {over.rec.id})"))
        for rid, field in sorted(baseline - seen):
            if field == "body":
                continue  # the body budget's own entries, judged below
            findings.append(Finding(
                "stale-baseline", WARN, budget_mod.BASELINE_PATH,
                f"{rid} {field} is within budget now, or the record is gone; "
                f"run reg lint --write-baseline"))

    # The body budget: the same baseline file, `<ID> body` entries, but only
    # ever a warning -- a long body costs the reader who opens the record, not
    # every prompt the way a header field does. Off means silent, stale
    # entries included, for the reason the field block gives above.
    if store.config.body_budget:
        baseline = budget_mod.load_baseline(root)
        seen_bodies: set[str] = set()
        for over in budget_mod.body_over_budget(store):
            seen_bodies.add(over.rec.id)
            grand = over.key in baseline
            findings.append(Finding(
                "body-too-long" if grand else "body-too-long-new", WARN, over.rec.path,
                f"body is {over.length} words, over the {over.budget}-word budget"
                + ("" if grand else
                   "; keep the claim and the evidence a reader needs, and cut the history "
                   "(git has it)")))
        for rid, field in sorted(baseline):
            if field == "body" and rid not in seen_bodies:
                findings.append(Finding(
                    "stale-baseline", WARN, budget_mod.BASELINE_PATH,
                    f"{rid} body is within budget now, or the record is gone; "
                    f"run reg lint --write-baseline"))

    # -- duplicate numbers ------------------------------------------------
    for number, recs in sorted(store.duplicates().items()):
        where = ", ".join(r.path for r in recs)
        findings.append(Finding(
            "duplicate-id", ERROR, recs[0].path,
            f"number {number:04d} is used by {len(recs)} records ({where}); "
            f"the counter is repo-wide so a number identifies exactly one record",
        ))

    # -- external tool contracts ------------------------------------------
    #
    # The manifest is checked only for parse errors, which block (ADR-0456).
    # The subsystem is imported only when `tools_enabled` says it is live
    # (ADR-0270).
    if store_mod.tools_enabled(store.config, root):
        from . import tools as tools_mod
        for msg in store.tool_errors:
            findings.append(Finding("parse-error", ERROR, tools_mod.TOOLS_PATH, msg))

    # -- markers, the other direction -------------------------------------
    if check_markers:
        excludes = list(store.config.marker_exclude)
        record_paths = {anchors.norm_rel(r.path) for r in store.records}
        # FILTERED BEFORE THE SCAN, not inside it. Both tests are on the PATH
        # alone, so a file they reject has no finding either way -- but applied
        # to the findings they reject it after `scan_markers` has opened it and
        # read every line. On this tree that is 493 of 1023 files opened to
        # produce nothing, the records themselves and `**/*.md` among them.
        normalised = ((rel, anchors.norm_rel(rel)) for rel in scan_files)
        marker_files = [rel for rel, rel_p in normalised
                        if rel_p not in record_paths
                        and not (excludes and anchors.record_matches_path(
                            excludes, rel_p))]
        for rel, line_no, token in anchors.scan_markers(root, marker_files):
            hits = store.get(token)
            if not hits:
                # A marker is a claim that a record governs this line, which a
                # removed record cannot do -- so a tombstone does not excuse it.
                removed = store.tombstone_for(token)
                findings.append(Finding(
                    "dangling-marker", ERROR, rel,
                    (f"@reg {token} names a removed record ({removed.id}, "
                     f"{tombstones_mod.TOMBSTONES_PATH}); repoint the marker or drop it")
                    if removed else f"@reg {token} names no record", line_no,
                ))
                continue
            parsed = record_mod.parse_id(token)
            if parsed and parsed[0] and all(parsed[0] != h.prefix for h in hits):
                findings.append(Finding(
                    "stale-prefix", WARN, rel,
                    f"@reg {token} uses prefix {parsed[0]!r} but record "
                    f"{hits[0].id} is {hits[0].prefix!r} -- auto-fixable, "
                    f"the number is the identity", line_no,
                ))

    findings.extend(_apply_acks(store, findings))
    findings.sort(key=lambda f: (f.severity != ERROR, f.path, f.line or 0, f.rule))
    return findings


# ---------------------------------------------------------------------------
# acknowledgements -- a warning's state between "present" and "fixed"
# ---------------------------------------------------------------------------

#: One line per acknowledged warning: `<record id or path> <rule> <reason>`.
ACKS_PATH = ".reg/lint-acks"

#: Rules that already have a state of their own, so an ack line for them would
#: be a second spelling of one decision: the budget ratchet grandfathers
#: `field-too-long` through `.reg/budget-baseline`.
_ACK_ELSEWHERE = {"field-too-long": ".reg/budget-baseline (reg lint --write-baseline)",
                  "body-too-long": ".reg/budget-baseline (reg lint --write-baseline)"}

BASELINE_ACK = "grandfathered in " + budget_mod.BASELINE_PATH


def load_acks(root: str) -> list[tuple[int, str, str, str]]:
    """`(line_no, subject, rule, reason)` for every non-comment line; `reason`
    is "" when the line has none, which `_apply_acks` reports rather than
    honours. Absent file: no acknowledgements."""
    try:
        with open(os.path.join(root, ACKS_PATH), encoding="utf-8") as fh:
            lines = fh.read().splitlines()
    except FileNotFoundError:
        return []
    out = []
    for n, raw in enumerate(lines, 1):
        text = raw.strip()
        if not text or text.startswith("#"):
            continue
        parts = text.split(None, 2)
        parts += [""] * (3 - len(parts))
        out.append((n, parts[0], parts[1], parts[2].strip()))
    return out


def _apply_acks(store, findings: list[Finding]) -> list[Finding]:
    """Mark acknowledged warnings in place; return the `bad-ack` findings.

    An acknowledgement costs what recording costs -- a line with a reason --
    because one cheaper than an `@reg` marker naming a record becomes the reflex
    (TODO-0434). So a line with no reason acknowledges nothing, an ERROR is
    never acknowledgeable (zero false positives means there is nothing to
    accept), and a line that matches no finding is reported, as `stale-baseline`
    is: an ack outliving its finding would silently cover the next one.

    A finding on a record is acknowledged by the record's ID, not its path: the
    slug in a filename follows the title, and an ack should survive a retitle.
    Anything else -- a marker in a source file -- is named by its path.
    """
    by_path = {anchors.norm_rel(r.path): r.id for r in store.records if r.id}

    def subject(f: Finding) -> str:
        return by_path.get(anchors.norm_rel(f.path), f.path)

    for f in findings:
        if f.rule in ("field-too-long", "body-too-long"):
            f.ack = BASELINE_ACK
    bad: list[Finding] = []
    for line_no, subj, rule, reason in load_acks(store.root):
        problem = None
        if not rule:
            problem = "needs `<record id or path> <rule> <reason>`"
        elif rule not in RULES:
            problem = f"{rule!r} is not a lint rule"
        elif RULES[rule][0] == ERROR:
            problem = f"{rule} is an error; errors are fixed, never acknowledged"
        elif rule in _ACK_ELSEWHERE:
            problem = f"{rule} is acknowledged through {_ACK_ELSEWHERE[rule]}"
        elif rule == "bad-ack":
            problem = "bad-ack is fixed in this file, not acknowledged in it"
        elif not reason:
            problem = f"{subj} {rule} has no reason; an acknowledgement without one is a suppression"
        else:
            hits = [f for f in findings if f.rule == rule and subject(f) == subj]
            if not hits:
                problem = (f"{subj} {rule} matches no current finding -- it was fixed, "
                           f"or the subject is misspelt; delete the line")
            for f in hits:
                f.ack = reason
        if problem:
            bad.append(Finding("bad-ack", WARN, ACKS_PATH, problem, line_no))
    return bad


# ---------------------------------------------------------------------------
# warning summary -- so a warning class cannot bury the errors
# ---------------------------------------------------------------------------

SUMMARY_SAMPLE = 3


def summarise_warnings(warns: list["Finding"]) -> list[str]:
    """One line per rule: how many, and the first three paths.

    Not cosmetic. On this repository a single heuristic rule accounted for 115
    of 130 warnings, so `reg lint` printed 130 lines above a footer saying
    "0 error(s)" -- and an ERROR arriving in that output is one line in a
    hundred-and-thirty. A reader who has learned to skip the block skips the
    error with it, which is the exact failure the severity split exists to
    prevent, one level up.

    Errors are NEVER summarised. They are zero-false-positive and each one is
    an individual thing to fix; collapsing them would trade the noise problem
    for a worse one.

    The count is of FINDINGS, not of distinct paths, and the sample is the
    first ``SUMMARY_SAMPLE`` findings in the order `lint` already sorted them
    (by path) -- so "and N more" always adds up to the count, including when
    one record trips the same rule twice.
    """
    groups: dict[str, list[Finding]] = {}
    for f in warns:
        groups.setdefault(f.rule, []).append(f)

    out: list[str] = []
    for rule in sorted(groups):
        items = groups[rule]
        sample = items[:SUMMARY_SAMPLE]
        shown = ", ".join(f"{f.path}:{f.line}" if f.line else f.path for f in sample)
        rest = len(items) - len(sample)
        tail = f" ... and {rest} more" if rest else ""
        out.append(f"{WARN:5s} {rule:22s} {len(items)} warning(s): {shown}{tail}")
    return out


_GLOB_META = "*?["


def _normalise_glob(glob: str) -> str:
    """A glob in the one spelling the matcher understands.

    Three spellings name a real file to a human and nothing to the matcher: a
    leading `./`, a Windows `\\` separator, and a trailing `/`. The caller
    reports the difference rather than swallowing it -- see the `dangling-glob`
    branch -- because `record_matches_path` matches the RAW string at retrieval
    time, so a record accepted in a spelling only the linter normalises would
    govern nothing and say so nowhere.
    """
    out = anchors.norm_rel(glob.replace("\\", "/"))
    while len(out) > 1 and out.endswith("/"):
        out = out[:-1]
    return out


def _escapes_root(rel: str) -> bool:
    """True if a repo-relative spelling leads out of the repository.

    SEGMENT-WISE, not a `../` prefix test: `docs/../../../etc/hostname` escapes
    exactly as surely as `../etc/hostname`, and a prefix test reads it as
    in-tree. Every such path goes to the tree listing, which cannot match one --
    no listed path has a `..` segment -- so the answer is "no", which is the
    only answer this rule may give about a file outside the repository.

    Segments rather than a realpath-prefix check against the canonical root,
    deliberately: the question is about the GLOB's spelling, and the two differ
    on an in-tree symlink pointing out of the tree. That is a path this
    repository does contain and does anchor to; realpath would refuse it.
    """
    return os.path.isabs(rel) or ".." in rel.split("/")


def _names_a_directory(root: str, glob: str) -> bool:
    """True if this glob is a literal naming a directory that is there.

    `isdir` follows symlinks, so a symlink TO a directory answers True as well.
    That is intended: it governs no file either.
    """
    if _escapes_root(glob) or any(ch in glob for ch in _GLOB_META):
        return False
    return os.path.isdir(os.path.join(root, glob))


def _prefixes(rel: str):
    """Every leading path of ``rel``, shortest first, ending with ``rel``."""
    parts = rel.split("/")
    for i in range(1, len(parts) + 1):
        yield "/".join(parts[:i])


def _glob_hits_anything(root: str, glob: str, files=None) -> bool:
    """True if any FILE path in the tree matches this glob.

    PRECONDITION: `glob` is already `_normalise_glob`-normalised. This applies
    `norm_rel` and nothing else, so a Windows `\\` separator reaching here is
    tested as a filename containing backslashes -- `lexists` says no, and a
    file sitting right there is reported as absent. The anchor loop normalises
    first, deliberately, because it also has to REPORT the difference between
    the two spellings; a caller reaching in directly (the suites do) must
    normalise for itself.

    A glob with no metacharacter is a path, and a path is answered by ONE
    `lexists` -- no listing, no regex, no scan of the tree. That is not only
    the fast case, it is the common one: 538 of this repo's 550 affects globs
    are literal. `lexists`, not `exists`, for the same reason the listing is
    now unfiltered -- a symlink is a path that is there.

    And `not isdir` beside it, because a glob is matched against FILE paths:
    the listing this replaced yielded files only, so `affects: docs/adr` was an
    error, and answering it with a bare `lexists` let a directory satisfy the
    blocking gate while `record_matches_path(['docs/adr'], 'docs/adr/a.md')` is
    False -- an anchor that lints clean and governs nothing, which is the exact
    failure `dangling-glob` exists to catch. `isdir` follows symlinks, so a
    symlink to a directory is refused too; it governs no file either. A broken
    symlink still passes: `lexists` sees it, `isdir` does not.

    `files` is the tree listing, walked ONCE by the caller, and it must be the
    EXISTENCE listing (`for_scan=False`): this rule blocks commits, and the
    scan-filtered one answers a different question. Walking per glob is
    quadratic in a way that does not look quadratic at the call site: at 74
    records it meant 168 full traversals, 92k `lstat` calls and 6.2 of `lint`'s
    7.0 seconds -- slow enough to keep the check out of pre-commit, which is the
    one place it has to run to be worth having.
    """
    rel = anchors.norm_rel(glob)
    if not _escapes_root(rel) and not any(ch in rel for ch in _GLOB_META):
        full = os.path.join(root, rel)
        return os.path.lexists(full) and not os.path.isdir(full)
    rx = anchors.glob_to_regex(glob)
    listing = files if files is not None else anchors.iter_repo_files(root, for_scan=False)
    for candidate in listing:
        if rx.match(anchors.norm_rel(candidate)):
            return True
    return False


def _supersession(store) -> list[Finding]:
    """Both halves of every supersession agree, and no chain loops (TODO-0430).

    `superseded_by` on the old record and `supersedes` on the new one are one
    fact stored twice, deliberately -- a reader of either file, the hook and
    the rendered rules all see it without a registry-wide lookup. The price is
    that the two can disagree, and this is what makes that a blocking error
    rather than drift. `reg supersede` writes both and repairs a one-sided one.
    A chain (A by B, B by C) is legitimate history; only a loop is refused.
    """
    out: list[Finding] = []
    by_id = {r.id: r for r in store.records if r.id}
    for rec in store.records:
        succ_id = rec.superseded_by
        if succ_id == rec.id:
            out.append(Finding("supersede-self", ERROR, rec.path,
                               f"{rec.id} names itself in superseded_by"))
        elif succ_id and succ_id not in by_id and store.tombstone_for(succ_id):
            out.append(Finding(
                "supersede-removed", ERROR, rec.path,
                f"superseded_by names {succ_id}, a removed record; a successor must "
                "stay -- retire the record it replaced instead"))
        elif succ_id and succ_id in by_id:
            succ = by_id[succ_id]
            if succ.kind_name != "decision":
                out.append(Finding(
                    "supersede-target-kind", ERROR, rec.path,
                    f"superseded_by names {succ_id}, a {succ.kind_name}; only a "
                    "decision supersedes"))
            if rec.id not in succ.supersedes:
                out.append(Finding(
                    "supersede-asymmetric", ERROR, rec.path,
                    f"superseded by {succ_id}, whose supersedes does not list "
                    f"{rec.id}; run `reg supersede {rec.id} {succ_id}`"))
        for back in rec.supersedes:
            if back == rec.id:
                out.append(Finding("supersede-self", ERROR, rec.path,
                                   f"{rec.id} lists itself in supersedes"))
                continue
            if back not in by_id and store.tombstone_for(back):
                continue  # the replaced record was retired; the history stands
            if back not in by_id:
                out.append(Finding("dangling-reference", ERROR, rec.path,
                                   f"supersedes {back}, which names no record"))
                continue
            if by_id[back].superseded_by != rec.id:
                out.append(Finding(
                    "supersede-asymmetric", ERROR, rec.path,
                    f"supersedes {back}, whose superseded_by does not name "
                    f"{rec.id}; run `reg supersede {back} {rec.id}`"))
        # A loop is reported once, on its lowest id, not once per member.
        seen, cur = [rec.id], succ_id
        while cur and cur in by_id and cur not in seen:
            seen.append(cur)
            cur = by_id[cur].superseded_by
        if cur == rec.id and len(seen) > 1 and rec.id == min(seen):
            out.append(Finding(
                "supersede-cycle", ERROR, rec.path,
                "superseded_by loops: " + " -> ".join(seen + [rec.id])))
    return out


# ---------------------------------------------------------------------------
# Self-test: plant each rule's FAILING path and assert the rule fires.
# "A check that cannot fail is decoration" applies to our own checks first.
# ---------------------------------------------------------------------------

_GOOD = """---
id: FLBK-0001
kind: fallback
title: A well formed record
disposition: eliminated
affects:
  - src/app.py
created: 2026-08-27
---

Body.
"""


#: A decision, for the supersession cycle: only a decision may be superseded.
#: Filed beside the fallbacks rather than in an ADR directory, because the
#: self-test's store is built on a default Config and `wrong-dir` is not what
#: that case asserts.
_ADR = _GOOD.replace("id: FLBK-0001", "id: ADR-0000").replace(
    "kind: fallback", "kind: decision").replace("disposition: eliminated", "disposition: accepted")


def _fixture(tmp: str, name: str, text: str) -> None:
    # A plain `open(..., "w")` on purpose, and the one place in `reg` that is:
    # `tmp` is `self_test`'s own mkdtemp, so this builds throwaway INPUT rather
    # than registry state. `atomic.atomic_write_text` protects a file that
    # already holds something someone would miss; there is nothing here to
    # lose, and routing a fixture through it would only make the writer look
    # load-bearing where it is not.
    path = os.path.join(tmp, "docs", "registry", name)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(text)


def _planted_cases() -> dict[str, tuple]:
    """rule -> (filename, contents) or (filename, contents, extras) that MUST fire it.

    `extras` is `{relative_path: text}` written under the fixture root before the
    lint runs. It exists for the budget ratchet, whose two grandfathering rules
    are properties of a file OUTSIDE docs/registry -- `.reg/budget-baseline` --
    so a fixture that could only write a record could not plant them at all.
    """
    g = _GOOD
    return {
        "parse-error": ("FLBK-0002-x.md", "---\nid: [nope]\n---\n\nb\n"),
        "missing-field": ("FLBK-0003-x.md", g.replace("title: A well formed record\n", "")),
        "missing-disposition": ("FLBK-0004-x.md", g.replace("disposition: eliminated\n", "")),
        "unknown-kind": ("FLBK-0005-x.md", g.replace("kind: fallback", "kind: nonsense")),
        "unknown-disposition": ("FLBK-0006-x.md", g.replace("disposition: eliminated", "disposition: sortof")),
        "missing-falsifier": ("FLBK-0007-x.md", g.replace(
            "disposition: eliminated", "disposition: accepted\nreason: we keep it")),
        "no-anchor": ("FLBK-0008-x.md", g.replace("affects:\n  - src/app.py\n", "affects: ''\n")),
        "bad-date": ("FLBK-0009-x.md", g.replace("created: 2026-08-27", "created: yesterday")),
        "bad-id": ("FLBK-0010-x.md", g.replace("id: FLBK-0001", "id: banana")),
        "prefix-mismatch": ("ADR-0011-x.md", g.replace("id: FLBK-0001", "id: ADR-0011")
                            .replace("kind: fallback", "kind: fallback")),
        "orphan-gloss": ("FLBK-0012-x.md", g.replace("created:", "pattern_gloss: a shape\ncreated:")),
        "missing-gloss": ("FLBK-0013-x.md", g.replace("created:", "pattern: P-0007\ncreated:")),
        "dangling-glob": ("FLBK-0014-x.md", g.replace("- src/app.py", "- no/such/place/*.zz")),
        # `src/link.py` is the symlink `self_test` plants beside `app.py`. The
        # anchor is LITERAL on purpose: the rule is scoped to literals, because
        # only a literal has one target to name.
        "symlink-anchor": ("FLBK-0021-x.md", g.replace("- src/app.py", "- src/link.py")),
        "excluded-anchor": ("FLBK-0018-x.md", g.replace("- src/app.py", "- .git/hooks/*")),
        "bad-symbol": ("FLBK-0015-x.md", g.replace(
            "created:", "symbols:\n  - src/app.py::not_defined_anywhere\ncreated:")),
        "filename-mismatch": ("FLBK-0099-x.md", g),
        "affects-not-list": ("FLBK-0017-x.md", g.replace(
            "affects:\n  - src/app.py\n", "affects: src/app.py\n")),
        "unanchored-body-path": ("FLBK-0016-x.md", g.replace(
            "Body.", "Not fixed here: `src/other.py` still defaults to the old name.")),
        "body-placeholder": ("FLBK-0035-x.md", g.replace(
            "Body.", record_mod.KINDS["fallback"].body_prompt + "\n\nBody.")),
        "dangling-reference": ("FLBK-0020-x.md", g.replace(
            "Body.", "The rest of the argument is in ADR-4242.")),
        # 401 chars: one over the 400 default, so the fixture proves the BOUNDARY
        # and not merely that some enormous value trips a rule. A fixture that
        # cleared the threshold by a mile would still pass if the comparison were
        # `>=` when it should be `>`, or if the budget were read from the wrong
        # key and defaulted to something small.
        # Grandfathered: the baseline names it, so the OLD warning fires.
        "field-too-long": ("FLBK-0019-x.md", g.replace(
            "disposition: eliminated",
            "disposition: accepted\nreason: " + ("x" * 401)
            + "\nreopen_when: never"),
            {".reg/budget-baseline": "FLBK-0001 reason\n"}),
        # Not in any baseline: the ratchet's error. Same 401-char boundary.
        "field-too-long-new": ("FLBK-0022-x.md", g.replace(
            "disposition: eliminated",
            "disposition: accepted\nreason: " + ("x" * 401)
            + "\nreopen_when: never")),
        # The baseline names a field that is fine: prune it.
        "stale-baseline": ("FLBK-0023-x.md", g,
            {".reg/budget-baseline": "FLBK-0001 reason\n"}),
        # An ack line with no reason acknowledges nothing, and says so.
        "bad-ack": ("FLBK-0027-x.md", g,
            {".reg/lint-acks": "FLBK-0027 unanchored-body-path\n"}),
        # The falsifier/check split, both advisory. The first is a reopen_when
        # that IS a command; the second is a check at 401 chars -- one over the
        # 400 default, so the fixture proves the boundary rather than that some
        # enormous value trips something. `check` is deliberately absent from
        # `field_budget_fields`, so this must fire `long-check` and NOT
        # `field-too-long-new`.
        "command-in-falsifier": ("FLBK-0025-x.md", g.replace(
            "created:", "reopen_when: grep -q x f\ncreated:")),
        "long-check": ("FLBK-0026-x.md", g.replace(
            "created:", "check: " + ("x" * 401) + "\ncreated:")),
        # A real command word, then a sentence: `reg verify` would run the
        # command.
        "prose-in-check": ("FLBK-0028-x.md", g.replace(
            "created:", "check: bash x.sh --list and compare the rows.\ncreated:")),
        # The four supersession shapes. A second record comes in as an extra;
        # the cycle needs two decisions naming each other on both sides, so it
        # is symmetric and fires `supersede-cycle` and nothing else of its own.
        "supersede-self": ("FLBK-0029-x.md", g.replace(
            "id: FLBK-0001", "id: FLBK-0029").replace(
            "created:", "superseded_by: FLBK-0029\ncreated:")),
        "supersede-target-kind": ("FLBK-0030-x.md", g.replace(
            "id: FLBK-0001", "id: FLBK-0030").replace(
            "created:", "superseded_by: FLBK-0031\ncreated:"),
            {"docs/registry/FLBK-0031-y.md": g.replace("id: FLBK-0001", "id: FLBK-0031")
             .replace("created:", "supersedes:\n  - FLBK-0030\ncreated:")}),
        "supersede-asymmetric": ("FLBK-0032-x.md", g.replace(
            "id: FLBK-0001", "id: FLBK-0032").replace(
            "created:", "supersedes:\n  - FLBK-0033\ncreated:"),
            {"docs/registry/FLBK-0033-y.md": g.replace("id: FLBK-0001", "id: FLBK-0033")}),
        "supersede-cycle": ("ADR-0034-x.md", _ADR.replace("ADR-0000", "ADR-0034").replace(
            "created:", "superseded_by: ADR-0035\nsupersedes:\n  - ADR-0035\ncreated:"),
            {"docs/registry/ADR-0035-y.md": _ADR.replace("ADR-0000", "ADR-0035").replace(
                "created:", "superseded_by: ADR-0034\nsupersedes:\n  - ADR-0034\ncreated:")}),
        # The body budget: 251 words, one over the 250 default, baselined and not.
        "body-too-long": ("FLBK-0044-x.md", g.replace("id: FLBK-0001", "id: FLBK-0044").replace(
            "Body.", "w " * 251), {".reg/budget-baseline": "FLBK-0044 body\n"}),
        "body-too-long-new": ("FLBK-0045-x.md", g.replace("id: FLBK-0001", "id: FLBK-0045").replace(
            "Body.", "w " * 251)),
        # The three tombstone shapes. `.reg/tombstones` is a file outside the
        # record directory, so each comes in as an extra.
        "tombstone-unreadable": ("FLBK-0040-x.md", g.replace("id: FLBK-0001", "id: FLBK-0040"),
            {".reg/tombstones": "not a tombstone\n"}),
        "tombstone-collision": ("FLBK-0041-x.md", g.replace("id: FLBK-0001", "id: FLBK-0041"),
            {".reg/tombstones":
             "ADR-0041\t2026-11-22\taccepted\tdocs/adr/ADR-0041-y.md\t-\tGone\n"}),
        "tombstone-duplicate": ("FLBK-0046-x.md", g.replace("id: FLBK-0001", "id: FLBK-0046"),
            {".reg/tombstones":
             "ADR-0047\t2026-11-22\taccepted\tdocs/adr/ADR-0047-y.md\t-\tGone\n" * 2}),
        "supersede-removed": ("ADR-0042-x.md", _ADR.replace("ADR-0000", "ADR-0042").replace(
            "created:", "superseded_by: ADR-0043\ncreated:"),
            {".reg/tombstones":
             "ADR-0043\t2026-11-22\taccepted\tdocs/adr/ADR-0043-y.md\t-\tGone\n"}),
        # No `affects` AT ALL, which is what `reg import` writes for a record
        # whose text named no extant path -- so this plants the exact shape the
        # downgrade has to absorb (missing-field + no-anchor), not a stand-in.
        "import-incomplete": ("FLBK-0024-x.md",
            g.replace("affects:\n  - src/app.py\n", "")
             .replace("created:", "imported: 2026-09-12\ncreated:")),
    }


def self_test(verbose: bool = False) -> tuple[int, list[str]]:
    """Build a throwaway repo per rule and assert the rule fires. Returns (n, failures)."""
    import shutil
    import tempfile

    failures: list[str] = []
    cases = _planted_cases()
    checked = 0
    # TWO sets, and the difference is the whole guarantee.
    #
    # `covered` is the union of every finding every fixture produced. It is NOT
    # evidence a rule is tested: a malformed fixture trips several rules at
    # once, so a rule's id appears there the moment any fixture emits it
    # incidentally. Measured on this suite, 12 of the 25 record fixtures emit
    # `filename-mismatch` and the `no-anchor` fixture alone emits four rules --
    # so with `covered` as the meta-check's input, deleting `filename-mismatch`'s
    # own planted case left the self-test entirely green. The next rule that
    # fires on a common malformation would have been marked covered by a fixture
    # asserted for something else, and "you cannot add a rule without a planted
    # failure" would quietly have stopped being true.
    #
    # `asserted` is joined only by a rule some block actually CHECKED FOR, and
    # it is what the meta-check diffs `RULES` against. `covered` is kept to make
    # the failure message useful: "emitted somewhere but asserted by nothing" is
    # a different fix from "never seen at all".
    covered: set[str] = set()
    asserted: set[str] = set()

    for rule, case in sorted(cases.items()):
        fname, text = case[0], case[1]
        extras = case[2] if len(case) > 2 else {}
        tmp = tempfile.mkdtemp(prefix="reg-selftest-")
        try:
            os.makedirs(os.path.join(tmp, "src"), exist_ok=True)
            for f in ("app.py", "other.py"):
                with open(os.path.join(tmp, "src", f), "w", encoding="utf-8") as fh:
                    fh.write("def hello():\n    return 1\n")
            # Planted for every case rather than for the one that anchors to it:
            # a symlink nobody anchors to is inert here -- no rule looks at
            # unreferenced files -- and building it in the shared setup keeps
            # `symlink-anchor` in the table above, where the meta-check can see
            # that every rule has a planted failure.
            os.symlink("app.py", os.path.join(tmp, "src", "link.py"))
            _fixture(tmp, fname, text)
            for rel, body in extras.items():
                full = os.path.join(tmp, rel)
                os.makedirs(os.path.dirname(full), exist_ok=True)
                with open(full, "w", encoding="utf-8") as fh:
                    fh.write(body)
            st = store_mod.Store(tmp, store_mod.Config()).load()
            got = {f.rule for f in lint(st, check_markers=False)}
            covered |= got
            asserted.add(rule)
            checked += 1
            if rule not in got:
                failures.append(f"{rule}: planted failure did NOT fire (got: {sorted(got) or 'nothing'})")
            elif verbose:
                print(f"  ok   {rule}")
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    # The good record must be clean, or every rule above is meaningless.
    tmp = tempfile.mkdtemp(prefix="reg-selftest-")
    try:
        os.makedirs(os.path.join(tmp, "src"), exist_ok=True)
        with open(os.path.join(tmp, "src", "app.py"), "w", encoding="utf-8") as fh:
            fh.write("def hello():\n    return 1\n")
        _fixture(tmp, "FLBK-0001-a-well-formed-record.md", _GOOD)
        st = store_mod.Store(tmp, store_mod.Config()).load()
        noise = lint(st, check_markers=False)
        checked += 1
        if noise:
            failures.append("clean record produced findings: "
                            + "; ".join(f.format() for f in noise))
        elif verbose:
            print("  ok   clean-record-is-clean")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    # dangling-reference reads the MINTED id shape, and only that. Three cases,
    # and the two negative ones are the point: this rule is an ERROR, so a
    # citation it invents is the defect that teaches people to suppress a check
    # (see `_INDENTED_RE` above, which exists for the same reason). The planted
    # case in the table proves the rule can fire; these prove it does not fire
    # on text that cites nothing.
    #
    #   specimen   a record DISCUSSING the token `ADR-00nn` in its title, and a
    #              `check` holding `grep -oE 'ADR-00(0[1-9]|[1-3][0-9])'`.
    #              `ADR-00` was matched out of the middle of both while the
    #              number pattern was `\d{1,6}` -- reported as citing a record
    #              numbered 00. The two halves are now protected by different
    #              mechanisms and this one fixture still pins both: the title by
    #              the minted-id WIDTH, the check by being EXCLUDED from the
    #              scanned text (a check is code, and `ADR-0999` inside a grep
    #              pattern is a literal, not a pointer).
    #   real-missing  `ADR-9999` is minted-shaped and names nothing: it fires.
    #   suffixed   `ADR-0012abc` is not a citation of ADR-0012; the trailing
    #              boundary is `[A-Za-z0-9_]`, matching the leading one.
    #
    # `real-missing` shares the other two's fixture shape on purpose: a negative case
    # passes vacuously if its fixture stopped parsing, and the positive one
    # built the same way is what would go red instead.
    for label, text, must_fire in (
        ("specimen",
         _GOOD.replace("title: A well formed record",
                       "title: 127 bare ADR-00nn tokens resolve wrongly")
              .replace("created:",
                       "reopen_when: The bare-token count stops being 127.\n"
                       "check: \"test $(grep -oE 'ADR-00(0[1-9]|[1-3][0-9])'"
                       " f | wc -l) -ne 127\"\ncreated:"),
         False),
        ("real-missing",
         _GOOD.replace("title: A well formed record",
                       "title: The rest of the argument is in ADR-9999"),
         True),
        ("suffixed",
         _GOOD.replace("Body.", "The token ADR-0012abc cites no record."),
         False),
    ):
        tmp = tempfile.mkdtemp(prefix="reg-selftest-")
        try:
            os.makedirs(os.path.join(tmp, "src"), exist_ok=True)
            with open(os.path.join(tmp, "src", "app.py"), "w", encoding="utf-8") as fh:
                fh.write("x = 1\n")
            _fixture(tmp, "FLBK-0001-a-well-formed-record.md", text)
            st = store_mod.Store(tmp, store_mod.Config()).load()
            got = {f.rule for f in lint(st, check_markers=False)}
            covered |= got
            checked += 1
            fired = "dangling-reference" in got
            if fired and not must_fire:
                failures.append(f"dangling-reference/{label}: fired on text that "
                                "cites nothing")
            elif must_fire and not fired:
                failures.append(f"dangling-reference/{label}: did NOT fire on a "
                                f"real missing id (got: {sorted(got) or 'nothing'})")
            elif verbose:
                print(f"  ok   dangling-reference/{label}")
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    # The two area rules need a repository that lists areas, so each runs with
    # the list and without it: without, neither may fire.
    for rule, text in (
        ("unknown-area", _GOOD.replace("created:", "area: licence\ncreated:")),
        ("missing-area", _GOOD.replace("disposition: eliminated", "disposition: unreviewed")),
    ):
        tmp = tempfile.mkdtemp(prefix="reg-selftest-")
        try:
            os.makedirs(os.path.join(tmp, "src"), exist_ok=True)
            with open(os.path.join(tmp, "src", "app.py"), "w", encoding="utf-8") as fh:
                fh.write("x = 1\n")
            _fixture(tmp, "FLBK-0001-a-well-formed-record.md", text)
            with_list, without = (
                {f.rule for f in lint(store_mod.Store(tmp, store_mod.Config(cfg)).load(),
                                      check_markers=False)}
                for cfg in ({"areas": ["licensing"]}, {}))
            covered |= with_list | without
            asserted.add(rule)
            checked += 1
            if rule not in with_list:
                failures.append(f"{rule}: planted failure did NOT fire "
                                f"(got: {sorted(with_list) or 'nothing'})")
            elif rule in without:
                failures.append(f"{rule}: fired in a repository that lists no areas")
            elif verbose:
                print(f"  ok   {rule}")
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    # wrong-dir: a decision filed in the non-ADR directory.
    tmp = tempfile.mkdtemp(prefix="reg-selftest-")
    try:
        os.makedirs(os.path.join(tmp, "src"), exist_ok=True)
        with open(os.path.join(tmp, "src", "app.py"), "w", encoding="utf-8") as fh:
            fh.write("x = 1\n")
        _fixture(tmp, "ADR-0001-misfiled.md",
                 _GOOD.replace("id: FLBK-0001", "id: ADR-0001")
                      .replace("kind: fallback", "kind: decision")
                      .replace("disposition: eliminated", "disposition: accepted"))
        st = store_mod.Store(tmp, store_mod.Config()).load()
        got = {f.rule for f in lint(st, check_markers=False)}
        covered |= got
        asserted.add("wrong-dir")
        checked += 1
        if "wrong-dir" not in got:
            failures.append("wrong-dir: planted failure did NOT fire")
        elif verbose:
            print("  ok   wrong-dir")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    # Dangling and stale markers need a tree with code in it.
    tmp = tempfile.mkdtemp(prefix="reg-selftest-")
    try:
        os.makedirs(os.path.join(tmp, "src"), exist_ok=True)
        with open(os.path.join(tmp, "src", "app.py"), "w", encoding="utf-8") as fh:
            fh.write("# @reg 4242\n# @reg ADR-0001\ndef hello():\n    return 1\n")
        _fixture(tmp, "FLBK-0001-a-well-formed-record.md", _GOOD)
        st = store_mod.Store(tmp, store_mod.Config()).load()
        got = {f.rule for f in lint(st, check_markers=True)}
        covered |= got
        asserted |= {"dangling-marker", "stale-prefix"}
        checked += 2
        if "dangling-marker" not in got:
            failures.append("dangling-marker: planted failure did NOT fire")
        elif verbose:
            print("  ok   dangling-marker")
        if "stale-prefix" not in got:
            failures.append("stale-prefix: planted failure did NOT fire")
        elif verbose:
            print("  ok   stale-prefix")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    # Duplicate numbers across the two record directories.
    tmp = tempfile.mkdtemp(prefix="reg-selftest-")
    try:
        os.makedirs(os.path.join(tmp, "src"), exist_ok=True)
        with open(os.path.join(tmp, "src", "app.py"), "w", encoding="utf-8") as fh:
            fh.write("x = 1\n")
        _fixture(tmp, "FLBK-0001-a-well-formed-record.md", _GOOD)
        adr = os.path.join(tmp, "docs", "adr")
        os.makedirs(adr, exist_ok=True)
        with open(os.path.join(adr, "ADR-0001-clash.md"), "w", encoding="utf-8") as fh:
            fh.write(_GOOD.replace("id: FLBK-0001", "id: ADR-0001")
                          .replace("kind: fallback", "kind: decision")
                          .replace("disposition: eliminated", "disposition: accepted"))
        st = store_mod.Store(tmp, store_mod.Config()).load()
        got = {f.rule for f in lint(st, check_markers=False)}
        covered |= got
        asserted.add("duplicate-id")
        checked += 1
        if "duplicate-id" not in got:
            failures.append("duplicate-id: planted failure did NOT fire")
        elif verbose:
            print("  ok   duplicate-id")
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    # Meta-check: a rule nobody plants a failure for is a rule nobody tests.
    # This is how "wrong-dir" and "affects-not-list" were found untested.
    #
    # Diffed against `asserted`, never against `covered` -- see the comment on
    # those two at the top of this function for the fixture that proved the
    # difference.
    #
    # What this promises is per-RULE-ID, not per emission site. A rule emitted
    # from two places is proved to fire by a planted case that reaches ONE of
    # them, and a mutation to the other survives -- which is how one such rule
    # was found here. If you add a rule with more than one emission site, plant
    # one case here AND assert the other sites by MESSAGE in a suite, because a
    # rule-name grep is rescued by the sibling site.
    untested = sorted(set(RULES) - asserted)
    checked += 1
    if untested:
        seen = sorted(r for r in untested if r in covered)
        failures.append("rules with no planted failing case: " + ", ".join(untested))
        if seen:
            failures.append("... of those, emitted incidentally by some other "
                            "fixture but asserted by nothing: " + ", ".join(seen))
    elif verbose:
        print("  ok   every-rule-has-a-planted-failure")

    return checked, failures
