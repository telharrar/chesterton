#!/usr/bin/env python3
"""renumber.py -- move a record to a new number and carry its citations along.

The number IS the identity (prefix is decoration -- store.get resolves by
number). Two clones allocating from max+1 can hand out the same number, and a
merge then lands two records that claim it. This is the repair.

Three rewrite modes, and the default is the conservative one:

* ``records``   -- the record's own file, every other record's text, and every
                   ``@reg`` marker in the tree. Other text files that mention
                   the old id are REPORTED, line by line, never rewritten.
* ``everywhere`` -- ``records`` plus a word-bounded replacement in every
                   readable text file the tree walk visits.
* ``none``       -- the record's own file only.

A file `reg render` generated (it carries ``render.MARKER``) is in no mode:
it is derived from the records, its filename spells the id no rewrite can
change, and the next ``reg render`` overwrites whatever this wrote. They are
counted into ``Report.rendered`` and the caller points at ``reg render``.

When the old number is held by MORE THAN ONE record the mode is forced to
``none``: a sentence saying "see ADR-0246" cannot be attributed to either
twin, so rewriting it would be a guess, and this tool does not guess.

``attributed`` is the one way past that, and it is EVIDENCE rather than a
flag: `collisions` derives it from git -- the files added on this side since
the merge base -- so a citation in one of them was written on the loser's side
of the split and can only mean the loser. Every other file is still reported,
``--rewrite everywhere`` included. Nothing here consults git; the caller does,
and hands the answer down.

`collisions` is the whole repair: it finds every colliding number, picks the
survivor (on upstream > older ``created:`` > lexically first) and moves the
rest to fresh numbers, one reload per move so each allocation sees the last.
"""
from __future__ import annotations

import os
import re
from dataclasses import dataclass, field

from . import anchors
from . import atomic
from . import budget as budget_mod
from . import lint as lint_mod
from . import record as record_mod
from . import render as render_mod

__all__ = ["Report", "Group", "RenumberError", "renumber", "collisions"]

MODES = ("records", "everywhere", "none")


class RenumberError(ValueError):
    """A request that cannot be honoured: unknown path, taken number, bad mode."""


@dataclass
class Report:
    old_id: str
    new_id: str
    old_path: str
    new_path: str
    ambiguous: bool = False
    #: (repo-relative path, substitutions made)
    rewritten: list = field(default_factory=list)
    #: (repo-relative path, line number, line text) -- mentions left alone
    mentions: list = field(default_factory=list)
    #: rendered rules files skipped whole: `reg render` regenerates them from
    #: the records, so rewriting one is a change that the next render undoes --
    #: and MENTIONING one is worse than useless, because it reads as prose
    #: somebody has to go and fix by hand.
    rendered: int = 0


@dataclass
class Group:
    """One colliding number: who keeps it, who moves, and what could not move."""
    number: int
    survivor: str            # repo-relative path
    why: str                 # "on upstream" | "older created:" | "lexically first"
    losers: list = field(default_factory=list)      # paths, in move order
    reports: list = field(default_factory=list)     # Report per loser (empty on dry run)
    unreadable: list = field(default_factory=list)  # filename-only twins that cannot be moved
    planned: list = field(default_factory=list)     # (loser_path, new_id) on dry run
    failed: list = field(default_factory=list)      # (loser_path, reason) -- refused, not moved


def _read(full: str) -> str | None:
    try:
        with open(full, "r", encoding="utf-8") as fh:
            return fh.read()
    except (OSError, UnicodeDecodeError, ValueError):
        return None


def _write(full: str, text: str) -> None:
    atomic.atomic_write_text(full, text)


def _opaque(full: str, rel: str) -> bool:
    """A path this pass must not open: an atomic `.tmp` leftover, or a symlink.

    `is_scannable`'s two exclusions, for its reasons (see anchors.py) -- but a
    symlink matters more HERE than to a reader: `atomic_write_text` ends in
    `os.replace`, which replaces the LINK rather than writing through it, so
    rewriting a second name silently turns it into a regular file. The walk
    that feeds this is the EXISTENCE listing (`for_scan=False`), which yields
    both on purpose, so the filter has to be here.
    """
    return rel.endswith(".tmp") or os.path.islink(full)


def _over_budget(rec, field_name: str, budget: int, body_budget: int = 0) -> bool:
    if field_name == "body":
        try:
            return bool(body_budget) and budget_mod.body_words(rec.body) > body_budget
        except record_mod.BodyUnreadable:
            return False
    val = rec.meta.get(field_name)
    return bool(budget) and isinstance(val, str) and len(val) > budget


def _baseline_line_no(root: str, rid: str, field_name: str) -> int:
    """The 1-based line the entry sits on, or 0 when it cannot be found."""
    text = _read(os.path.join(root, budget_mod.BASELINE_PATH)) or ""
    for line_no, line in enumerate(text.splitlines(), 1):
        if line.split() == [rid, field_name]:
            return line_no
    return 0


def _carry_baseline(store, report, rec, twins) -> None:
    """Carry this record's `.reg/budget-baseline` entries to its new id.

    The baseline keys on ``<id> <field>``, so a renumber that ignores it turns
    a grandfathered field into the BLOCKING `field-too-long-new` and leaves the
    orphan behind as a `stale-baseline` warning: the repair breaks the commit
    it was run to fix. An entry NAMES the record rather than talking about it,
    so it moves in every mode, ``none`` included.

    The ambiguous case is settled by the FIELD, not the id. Two twins can spell
    the same id, and then the entry belongs to whichever of them is actually
    over budget; if both are, nothing here can tell them apart, so the entry
    stays put and is reported as a mention like any other citation this tool
    refuses to guess at.
    """
    entries = budget_mod.load_baseline(store.root)
    mine = sorted(f for rid, f in entries if rid == report.old_id)
    if not mine:
        return
    budget = store.config.field_budget
    body_budget = store.config.body_budget
    moved: set[tuple[str, str]] = set()
    for field_name in mine:
        if twins:
            if not _over_budget(rec, field_name, budget, body_budget):
                continue  # over budget on the twin, not here: not ours to move
            if any(_over_budget(t, field_name, budget, body_budget) for t in twins):
                report.mentions.append(
                    (budget_mod.BASELINE_PATH,
                     _baseline_line_no(store.root, report.old_id, field_name),
                     f"{report.old_id} {field_name}"))
                continue
        moved.add((report.old_id, field_name))
    if not moved:
        return
    entries = (entries - moved) | {(report.new_id, f) for _, f in moved}
    budget_mod.write_baseline(store.root, entries)
    report.rewritten.append((budget_mod.BASELINE_PATH, len(moved)))


def _carry_acks(store, report, twins) -> None:
    """Carry `.reg/lint-acks` lines that name this record to its new id.

    A line acknowledges a finding by the record's id, so one left on the old id
    matches nothing (`bad-ack`) and the warning it covered comes back. Like the
    baseline, it moves in every mode. With a twin still spelling the old id, the
    line could belong to either, so it stays and is reported as a mention.
    """
    path = os.path.join(store.root, lint_mod.ACKS_PATH)
    text = _read(path)
    if not text:
        return
    line_re = re.compile(r"^([ \t]*)%s(?=[ \t])" % re.escape(report.old_id), re.M)
    if twins:
        for line_no, line in enumerate(text.splitlines(), 1):
            if line_re.match(line):
                report.mentions.append((lint_mod.ACKS_PATH, line_no, line.strip()[:120]))
        return
    new_text, count = line_re.subn(r"\g<1>" + report.new_id, text)
    if count:
        _write(path, new_text)
        report.rewritten.append((lint_mod.ACKS_PATH, count))


def renumber(store, relpath: str, new_number: int, mode: str = "records", *,
             attributed: set | None = None) -> Report:
    if mode not in MODES:
        raise RenumberError(f"--rewrite must be one of {', '.join(MODES)}, not {mode!r}")
    rel = anchors.norm_rel(relpath)
    rec = next((r for r in store.records if r.path == rel), None)
    if rec is None:
        raise RenumberError(f"no record at {rel}")
    if store.tombstone_errors:
        raise RenumberError(".reg/tombstones has unreadable lines; run `reg lint` and fix them first")
    if any(t.number == new_number for t in store.tombstones):
        raise RenumberError(f"number {new_number:04d} belongs to a retired record "
                            "(.reg/tombstones) and is never reused")
    if new_number in store.taken_numbers():
        raise RenumberError(f"number {new_number:04d} is already taken")
    if new_number <= 0:
        raise RenumberError("the new number must be positive")

    old_id, old_number = rec.id, rec.number
    new_id = "%s-%04d" % (rec.prefix, new_number)
    ambiguous = len(store._by_number.get(old_number, [])) > 1
    # `attributed` is a caller that KNOWS which side of a merge each file came
    # from. Without one there is no way to tell which twin "see ADR-0246"
    # means, so the mode collapses to `none` and every mention is reported
    # instead of guessed at. An EMPTY set is still an answer -- "nothing is
    # attributable here" -- and differs from None, which is "nobody looked".
    if ambiguous and attributed is None:
        mode = "none"

    # -- the record's own file -------------------------------------------
    old_full = os.path.join(store.root, rel)
    text = _read(old_full)
    if text is None:
        raise RenumberError(f"cannot read {rel}")
    id_line = re.compile(r"^id:[ \t]*%s[ \t]*$" % re.escape(old_id), re.MULTILINE)
    text, n = id_line.subn(f"id: {new_id}", text, count=1)
    if n != 1:
        raise RenumberError(f"{rel} has no line 'id: {old_id}'")
    base = os.path.basename(rel)
    if not base.startswith(old_id):
        raise RenumberError(f"{rel} is not named after its id {old_id}")
    new_rel = os.path.join(os.path.dirname(rel), new_id + base[len(old_id):])
    new_full = os.path.join(store.root, new_rel)
    # The body budget's carry below measures this record's body, which is read
    # lazily from the OLD path -- gone after the unlink. Read it (and cache it)
    # while the file is still there.
    try:
        rec.body
    except record_mod.BodyUnreadable:
        pass
    atomic.atomic_write_text(new_full, text, overwrite=False)
    os.unlink(old_full)
    report = Report(old_id, new_id, rel, anchors.norm_rel(new_rel), ambiguous)

    # -- the prose-budget baseline ---------------------------------------
    # Before the citation pass, and outside it: `.reg` is pruned from every
    # tree walk (anchors.SKIP_DIRS), so this file is reached by name or not at
    # all -- and it is a keyed entry rather than prose, which is why it moves
    # under `--rewrite none` as well.
    twins = [r for r in store._by_number.get(old_number, [])
             if r is not rec and r.id == old_id]
    _carry_baseline(store, report, rec, twins)
    _carry_acks(store, report, twins)

    # -- citations ---------------------------------------------------------
    cite = re.compile(r"\b%s\b" % re.escape(old_id))
    # The prefix group is ANY prefix, not this record's: `reg` resolves a marker
    # by its NUMBER and lint carries a `stale-prefix` WARNING for exactly the
    # marker that still spells an id the record no longer has. Narrowing this to
    # `rec.prefix` would leave `@reg ADR-0001` pointing at a number nothing
    # holds any more -- promoting a tolerated warning to a blocking
    # `dangling-marker` error, on the one run whose whole job was to keep the
    # citations correct.
    # Any spelling of the number, as the marker scan reads one (`ID_NUMBER`):
    # `@reg 3` and `@reg ADR-3` resolve to record 3 as surely as `ADR-0003`,
    # and a pass that knew only `%04d` left them dangling, which lint blocks.
    marker = re.compile(r"(@reg[ \t]+)(?:%s-)?0*%d\b" % (record_mod.ID_PREFIX, old_number))
    record_paths = {r.path for r in store.records} - {rel} | {report.new_path}
    # The files a citation may be attributed to when the old number is
    # ambiguous. The record's own new file is always one of them: the caller
    # names the OLD path, which no longer exists by the time this runs.
    allowed = set(attributed or ()) | {report.new_path}

    # ONE read per file, and the marker test comes off it. Both passes below
    # used to open the file themselves -- so `--rewrite everywhere` read a file
    # twice and a rendered rules file was read, rewritten and then reported.
    # The body is threaded through instead, which also makes the second
    # substitution of an `everywhere` pass see the first one's result without a
    # re-read.
    def load(target_rel: str) -> str | None:
        full = os.path.join(store.root, target_rel)
        if _opaque(full, target_rel):
            return None
        return _read(full)

    # A record's `legacy_id:` is provenance, the id its SOURCE gave it, and
    # lint never reads it as a citation (`record_citations`). Rewritten, it
    # named a source file that was never imported, so a later import skipped
    # the real one as already done and mapped its citations to this record.
    provenance = re.compile(r"^legacy_id:")

    def rewrite(target_rel: str, body: str, pattern, replacement) -> str:
        if target_rel in record_paths:
            lines = body.splitlines(keepends=True)
            count = 0
            for i, line in enumerate(lines):
                if not provenance.match(line):
                    lines[i], n = pattern.subn(replacement, line)
                    count += n
            new_body = "".join(lines)
        else:
            new_body, count = pattern.subn(replacement, body)
        if count:
            _write(os.path.join(store.root, target_rel), new_body)
            report.rewritten.append((target_rel, count))
        return new_body

    # A record's OWN `id:` line is a claim to the number, not a citation of it.
    # The twin that keeps the number necessarily has one, so reporting it as an
    # unresolved mention invites the one repair that must not happen -- editing
    # the id of the record this run chose to leave alone -- and says nothing
    # the "keep <path>" line has not already said.
    own_id_line = re.compile(r"^id:[ \t]*%s[ \t]*$" % re.escape(old_id))

    def mention(target_rel: str, body: str) -> None:
        is_record = target_rel in record_paths
        for line_no, line in enumerate(body.splitlines(), 1):
            if is_record and (own_id_line.match(line) or provenance.match(line)):
                continue
            if cite.search(line):
                report.mentions.append((target_rel, line_no, line.strip()[:120]))

    def generated(body: str) -> bool:
        """A `reg render` output: derived from the records, so not prose.

        Rewriting one is a change the next `reg render` overwrites, and the
        filename still spells the old id either way -- renumbering cannot fix
        that, only regeneration can. Counted and skipped, so the caller can
        point at `reg render` instead of listing files a human would try to
        edit by hand.
        """
        return render_mod.MARKER in body

    # `attributed` OVERRIDES the mode, and in both directions: a file the caller
    # can prove belongs to this record is rewritten even under `none`, and a
    # file it cannot is only ever mentioned, even under `everywhere`. The mode
    # is a statement about how far to reach through PROSE; attribution is
    # evidence about one specific file, and evidence wins. `none` keeps its
    # plain meaning whenever the number was never ambiguous.
    if mode == "none" and not (ambiguous and attributed is not None):
        for target in anchors.iter_repo_files(store.root, store.config.skip_dirs, for_scan=False):
            if target == report.new_path:
                continue
            body = load(target)
            if body is None:
                continue
            if generated(body):
                report.rendered += 1
                continue
            mention(target, body)
        return report

    for target in sorted(record_paths):
        body = load(target)
        if body is None:
            continue
        if ambiguous and target not in allowed:
            # The surviving twin's own file above all: its `id:` line spells
            # the very id being replaced, so rewriting it would move the
            # record that was chosen to KEEP the number.
            mention(target, body)
        else:
            rewrite(target, body, cite, new_id)
    for target in anchors.iter_repo_files(store.root, store.config.skip_dirs, for_scan=False):
        if target in record_paths:
            continue
        body = load(target)
        if body is None:
            continue
        if generated(body):
            report.rendered += 1
            continue
        if ambiguous and target not in allowed:
            mention(target, body)
            continue
        if not anchors.record_matches_path(store.config.marker_exclude, target):
            body = rewrite(target, body, marker, r"\g<1>" + new_id)
        # An attributed file under an ambiguous number is rewritten whatever
        # the mode says: the evidence that it belongs to THIS record is the
        # same evidence in either mode, and `records` would otherwise report a
        # citation it can prove the owner of.
        if mode == "everywhere" or ambiguous:
            rewrite(target, body, cite, new_id)
        else:
            mention(target, body)
    return report


# ---------------------------------------------------------------------------
# collisions -- the whole repair, in one command
# ---------------------------------------------------------------------------

def _git(root: str, *args: str) -> str | None:
    """stdout of one git command, or None when git is absent or the command fails.

    Every failure is the same answer on purpose: a repository with no upstream,
    a directory that is not a work tree and a machine with no git all mean
    "there is no provenance to read here", and the caller falls back to
    `created:`. A timeout is in the same class -- this runs interactively.
    """
    import subprocess
    try:
        out = subprocess.run(["git", "-C", root, *args], stdout=subprocess.PIPE,
                             stderr=subprocess.PIPE, timeout=10, check=True)
    except (OSError, subprocess.CalledProcessError, subprocess.TimeoutExpired):
        return None
    return out.stdout.decode("utf-8", "replace")


def _upstream(root: str) -> str | None:
    up = _git(root, "rev-parse", "--abbrev-ref", "@{upstream}")
    return up.strip() if up and up.strip() else None


def _on_upstream_path(root: str, rel: str, upstream: str) -> bool:
    """Is this exact file in the upstream TREE?

    The question the tier asks is "has this record been pushed", and a tree is
    the direct answer to it. Walking history for the commit that added the file
    was the answer until 2026-09-18, and it was blind in the two situations the
    tier exists for, both of them normal:

    * `git log --diff-filter=A` SKIPS MERGE COMMITS -- a diff is not shown for
      one without `--diff-merges`. A record renumbered during someone else's
      collision repair is added by exactly such a commit, so its introduction
      was invisible and the tier saw no candidate.
    * Mid-merge, the incoming side's files are in the INDEX, not in any commit
      reachable from HEAD. `reg lint` blocks the merge commit precisely when
      there is a collision, so mid-merge is when this command runs.

    Either one alone drops the tier to zero candidates, and `len(on) == 1`
    then falls through to `created:` and the lexical tie-break -- which on
    2026-09-18 proposed moving a record already on origin/main and keeping the
    unpushed twin, the exact inversion this tier is here to prevent.

    A record renamed locally without a renumber would read as local, since the
    upstream path no longer exists. `renumber` is what renames a record file
    and it changes the number in the same move, so that state is not one this
    tool produces.
    """
    # `cat-file -e` prints nothing and exits non-zero when the path is absent,
    # so `_git` hands back "" for a hit and None for a miss.
    return _git(root, "cat-file", "-e", f"{upstream}:{rel}") is not None


def _added_off_upstream(root: str, upstream: str) -> set:
    """Files added on THIS side since the split: the loser's side.

    Three dots, so the diff runs from the merge base rather than from the
    upstream tip. The two-dot form also reports every file upstream DELETED
    that this side still holds -- present here, absent there, indistinguishable
    from an addition in a tree comparison -- and attributing a citation in one
    of those to the local twin is a guess, which is what `attributed` exists to
    avoid making.

    A tree diff for the same reason as above: the log form missed anything
    added inside a merge commit.
    """
    out = _git(root, "diff", "--name-only", "--diff-filter=A", f"{upstream}...HEAD")
    return {anchors.norm_rel(p) for p in (out or "").split("\n") if p.strip()}


def _choose(store, recs: list, upstream: str | None) -> tuple:
    """Survivor and the reason, in three tiers.

    `on upstream` first because it is the only tier that is not a convention:
    a record already pushed has been cited by everyone who pulled, so moving it
    breaks references outside this checkout, while the unpushed twin is cited
    only here. EXACTLY ONE on upstream, or the tier does not apply -- two
    pushed twins are a collision that reached the remote, and seniority there
    is not something `created:` can settle either.
    """
    if upstream:
        on = [r for r in recs if _on_upstream_path(store.root, r.path, upstream)]
        if len(on) == 1:
            return on[0], "on upstream"
    by_created = sorted(recs, key=lambda r: (str(r.meta.get("created", "")) or "9999", r.path))
    if str(by_created[0].meta.get("created", "")) != str(by_created[1].meta.get("created", "")):
        return by_created[0], "older created:"
    return sorted(recs, key=lambda r: r.path)[0], "lexically first"


def collisions(store, mode: str = "records", dry_run: bool = False) -> list:
    """Every colliding number, repaired -- or planned, under `dry_run`.

    One reload per move. `next_number` is DERIVED from what is on disk, so two
    moves planned against one snapshot would both be handed the same number:
    the very fault this command exists to repair, introduced by the repair.

    A loser that cannot be moved is recorded on its Group and the run goes on:
    every other collision is still repairable, and stopping would leave the
    ones already moved half-cited.
    """
    from . import store as store_mod
    root = store.root
    upstream = _upstream(root)
    # Computed ONCE: the walk is per-repository, not per-record, and it is the
    # same answer for every group in this run.
    attributed = _added_off_upstream(root, upstream) if upstream else set()
    groups: list = []
    for number, recs in sorted(store.duplicates().items()):
        survivor, why = _choose(store, recs, upstream)
        g = Group(number, survivor.path, why)
        g.losers = sorted(r.path for r in recs if r is not survivor)
        groups.append(g)
    # Filename-only twins: a file whose `id:` line cannot be read holds the
    # number too (store.filename_paths) but cannot be moved by rewriting that
    # line. Reporting the group without it would read as a complete repair of a
    # number that is still held twice.
    for g in groups:
        held = {r.path for r in store._by_number.get(g.number, [])}
        for rel in sorted(store.filename_paths_for(g.number)):
            if rel not in held:
                g.unreadable.append(rel)
    # Allocate the way `reg new` does. A repair that consulted only the local
    # tree would hand a loser a number a sibling clone has already pushed --
    # the same fault, one clone further out, committed by the command that
    # exists to repair it. Advisory exactly as it is there: a scan that cannot
    # run leaves the local answer and parks one notice on the store for the
    # caller to print.
    consult = store.config.allocate_from == "refs"
    if dry_run:
        nxt = store.next_number(consult_refs=consult)
        for g in groups:
            for loser in g.losers:
                rec = next(r for r in store.records if r.path == loser)
                g.planned.append((loser, "%s-%04d" % (rec.prefix, nxt)))
                nxt += 1
        return groups
    for g in groups:
        for loser in g.losers:
            fresh = store_mod.Store(root, store.config).load()
            try:
                rep = renumber(fresh, loser, fresh.next_number(consult_refs=consult), mode,
                               attributed=attributed | {loser})
            except RenumberError as exc:
                # ONE loser, not the run. A record whose filename disagrees
                # with its `id:` line is refused by `renumber`, and letting
                # that escape here aborts a repair that has already moved
                # earlier losers and rewritten their citations -- a half-done
                # repair reported as a traceback. The caller prints it and
                # exits non-zero instead.
                g.failed.append((loser, str(exc)))
            else:
                g.reports.append(rep)
            # The notice belongs to the run, not to the throwaway store that
            # allocated it, so it is carried back to the store the caller
            # holds. Every move in a run scans the same refs, so whichever one
            # had something to say says it for all of them.
            if fresh.last_ref_notice:
                store.last_ref_notice = fresh.last_ref_notice
    return groups
