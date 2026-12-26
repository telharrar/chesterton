#!/usr/bin/env python3
"""store.py -- locating a repository's records, and allocating the next ID.

Records are per-repo, git-tracked, one file per record. That is not a filing
preference, it is four properties a central database cannot provide: a record
DIFFS (a record is reasoning, and reasoning needs review), it BRANCH-SCOPES for
free, it BISECTS (a justification true in one week and false the next is
recoverable), and it SURVIVES A CLONE to another host or a collaborator.

There is no database and no committed index. At the scale this operates on, a
directory of small files is instantly greppable, and a committed index would be
a second source of truth that can disagree with the files -- the drift this tool
exists to prevent. Add caching only when something is measurably slow.

Two record directories, one rule
--------------------------------
``kind: decision`` lives in ``adr_dir`` (default ``docs/adr``); every other kind
lives in ``record_dirs`` (default ``docs/registry``). That is pure routing,
enforced by one lint rule, and it is worth it because ``docs/adr/`` is a genuine
cross-industry convention. A record still lives in exactly one file, so there is
no second description of anything.

The counter spans BOTH directories and is computed by scanning, never stored. A
counter file would be a second source of truth; and a repo-wide counter is what
makes ``FLBK-0008`` imply nothing else is 0008, which is what makes a bare
``@reg 0008`` marker unambiguous.

Config is parsed with the record frontmatter subset rather than ``tomllib``,
deliberately: one parser, already covered by tests, and no Python 3.11 floor on
a tool that wants to be adoptable anywhere.
"""
from __future__ import annotations

import os
import re
import sys

from . import anchors
from . import atomic
from . import frontmatter
from . import langset as langset_mod
from . import record as record_mod
from . import render as render_mod
from . import tombstones as tombstones_mod
from .record import Record

__all__ = ["Config", "Store", "StoreError", "find_repo_root", "DEFAULT_CONFIG",
           "CONFIG_PATH", "tools_enabled", "allocation_lock"]

CONFIG_PATH = os.path.join(".reg", "config")

# Paths never scanned for `@reg` markers. Documentation *about* markers is the
# common false positive -- a `@reg 0008` in prose, a docstring or a test fixture
# anchors nothing, and reporting it as dangling makes `lint` cry wolf on the very
# repo that documents the tool. A marker is a CODE affordance; a record reaches a
# document through an `affects` glob instead.
DEFAULT_MARKER_EXCLUDE = ["**/*.md", "**/*.rst", "**/*.txt"]

# Paths no advisory pass reads as CODE -- `scan`, `tool flags`, `tool discover`
# and the hook's tools block. They still exist (a record may anchor to them)
# and the marker lint still reads them; this answers only "is this source".
#
# The langset fallback is why the key is needed. `langset: shell` says what an
# extensionless, shebang-less file IS, and that is the right answer for a
# repository's dotfiles and the wrong one for everything else that shape:
# `.gitkeep`, a vendored LICENSE, an ssh config. `skip_dirs` cannot express it
# (a skipped tree is outside anchoring and lint too, ADR-0102) and a langset
# cannot (it decides by extension). Two defaults, both about files that are
# never code: the capture tree is reg's own output -- a captured help text
# quotes example invocations, so reading it as code makes the registry report
# on itself -- and a `.env` is the one file whose scanned LINES a finding
# would print, secrets included, on the terminal and into the pre-commit log.
DEFAULT_SCAN_EXCLUDE = [anchors.HELP_ROOT + "/**", "**/.env"]

#: Record-format version. Bumped ONLY when a change would make records written
#: by this reg unreadable to an older one, or vice versa -- a kind removed (as
#: ADR-0150 removed `format`), a required field added, a field's meaning
#: changed. Adding an optional field is not a bump.
#:
#: A registry declaring a HIGHER schema than this reg supports is refused, with
#: both numbers named. That is the whole benefit: without it the symptom is
#: `unknown kind 'format'`, which blames the record for the tool being old.
#: Forgetting to bump is SAFE -- it degrades to exactly that message, which
#: already blocks -- so unlike a staleness version this number cannot cause a
#: wrong answer by going stale (ADR-0314).
SCHEMA_VERSION = 1

#: An entry of `areas:`, and the word that stands for "has no area" where one is
#: asked for (`reg query --area none`), which therefore cannot name an area.
AREA_RE = re.compile(r"[a-z0-9]+(?:-[a-z0-9]+)*")
NO_AREA = "none"

DEFAULT_CONFIG = {
    "schema": SCHEMA_VERSION,
    "record_dirs": ["docs/registry"],
    "adr_dir": "docs/adr",
    "langset": "python",
    # Repository-registered langsets, in the header subset's "<key>=<value>"
    # string form (it has no nested mappings): `langset_ext` maps an extension
    # to a langset name (".go=go"), `langset_comment` names a langset's
    # full-line comment openers ("go=//", repeatable). Rules for a registered
    # name live in .reg/langsets/<name>.conf. A malformed entry is ignored and
    # noted, never fatal: the hook loads this config on every prompt.
    "langset_ext": [],
    "langset_comment": [],
    # `langset_file` maps a basename glob ("Dockerfile=shell", "*.bats=shell")
    # -- the only way to name a file with no extension; `langset_shebang` maps
    # an interpreter found on a `#!` line ("ruby=ruby"), checked before the
    # shipped table. Same "<key>=<value>" form, same ignore-and-note rule.
    "langset_file": [],
    "langset_shebang": [],
    "hook_budget": "4000",
    # -- PROSE BUDGETS ---------------------------------------------------
    # A record's frontmatter is RETRIEVAL, not the record. The body is where an
    # argument belongs; a `reopen_when` holding a four-command shell script or a
    # `reason` holding three sentences turns one record into a quarter of the
    # hook's whole budget, and every later file in the payload is starved of
    # context that would have fitted. Not hypothetical: a `done` record went
    # unseen while its own file was being edited, because a 1,032-character
    # `reopen_when` on an unrelated record had already spent the budget.
    #
    # `field_budget` is a RATCHET, and it used to be a warning and nothing
    # else. That was the right call while nothing enforced it and the wrong one
    # once 115 of them printed at every commit on this repository: length is a
    # judgement, a long field is sometimes right, and a rule that refuses a
    # commit over 115 fields nobody wrote today is one people learn to suppress.
    # So the two halves were split. `.reg/budget-baseline` (see reglib/budget.py)
    # names every `<id> <field>` that was already over when the rule arrived and
    # those still WARN, unchanged; a field NOT in it is the ERROR
    # `field-too-long-new`, which blocks, and whose message says this commit
    # introduced it -- the author who just wrote the field is the one who can
    # still cheaply fix it. The file only shrinks by default
    # (`reg lint --write-baseline` prunes what came back within budget);
    # `--accept-new` is the one way to grow it, and it prints every entry it
    # accepts, because an addition nobody saw is how the 115 accumulated.
    #
    # Setting this to 0 disables the whole thing -- no warning, no error, and no
    # `stale-baseline` noise about a baseline that is not being consulted.
    #
    # `hook_field_cap` is the operational half and consults none of it: it
    # truncates at RENDER time, so one verbose record cannot starve the rest
    # whatever its author decided, and whatever this rule did or did not block.
    "field_budget": "400",
    # Words in a record BODY, fenced code excluded. The body is evidence, read
    # when someone opens the record; a long one is usually a changelog that
    # grew dated corrections. Same ratchet and baseline as `field_budget`
    # (`<ID> body` entries), but only ever a warning. 0 disables it.
    "body_budget": "250",
    "field_budget_fields": ["title", "reason", "reopen_when", "pattern_gloss", "value"],
    "hook_field_cap": "240",
    # How many ROUNDS of the round-robin fill are guaranteed before the shared
    # budget may cut anything off. One round is one record for EVERY path in the
    # payload, so the default of 1 is the promise that no file in a payload is
    # silently absent. The name is kept because it is what a config file already
    # says; the unit changed with the fill (`reg._hook_fill`). It meant 3
    # RECORDS PER FILE while the loop ran file-by-file, which spent three
    # records on the first path before the second was looked at.
    "hook_min_per_file": "1",
    # How many paths a UserPromptSubmit payload may look up. A prompt is prose
    # and can name any number of files; each one costs at least a floor round,
    # so an uncapped prompt made hook_budget a floor rather than a cap
    # (measured: 24x at --budget 200 over six paths). PostToolUse names one
    # path and is never capped. 0 disables the cap.
    "hook_max_paths": "8",
    # Dispositions the hook RETIRES: named in the tail, never detailed. A
    # settled record still has to be visible -- a reader who cannot see that
    # ADR-0009 exists cannot tell it from a repo that never decided anything --
    # but it must not spend detail budget a live record needs. `query --file` is
    # the explicit read and ignores this entirely.
    "hook_hide_dispositions": ["superseded", "eliminated", "done", "wontfix"],
    # The areas of work a record's `area:` may name (ADR-0594). Empty by
    # default: a repository that lists none has no areas, and lint says nothing
    # about them.
    "areas": [],
    "marker_exclude": list(DEFAULT_MARKER_EXCLUDE),
    "scan_exclude": list(DEFAULT_SCAN_EXCLUDE),
    "skip_dirs": [],
    # Names `reg tool discover` must not propose. It ADDS to the shipped
    # trivial set rather than replacing it (ADR-0464).
    "tool_ignore": [],
    # Harnesses `reg render` writes native rules files for: claude, cursor,
    # copilot, agents (an index block in AGENTS.md), or a name `render_define`
    # declares. Empty by default. `claude` beside the Claude Code hook is safe:
    # on an Edit the hook stands down for a record whose rules file is current,
    # since reading the file already loaded it (TODO-0348).
    "render_targets": [],
    # Targets reg does not ship, as "<name>=<style>:<path>" -- the style is the
    # shape of a shipped target (claude | cursor | copilot | index) and the path
    # carries {id} in its file name for a per-record style
    # ("cline=claude:.clinerules/reg-{id}.md", "gemini=index:GEMINI.md").
    # A malformed entry is ignored and noted, like the langset keys.
    "render_define": [],
    # Where `reg new` looks for the highest number. `refs` (default) fetches and
    # walks every local and remote-tracking ref, so two clones that both push
    # stop colliding; `local` reads this tree only. Any failure under `refs`
    # falls back to `local` with one stderr line, never an error.
    "allocate_from": "refs",
    # The external-tool subsystem (ADR-0270). `auto` (the default) means
    # "active when .reg/tools exists". `off` is the opt-out stated: the
    # subsystem is never imported, `reg tool` refuses (ADR-0469), and lint skips
    # the manifest even where it is on disk. Unlike deleting `.reg/tools`, `off`
    # keeps the declarations.
    "tools": "auto",
    # Whether `reg verify` may RUN a record's `check`. A check is
    # repository-supplied code, the same class as a Makefile target -- but a
    # YAML field does not LOOK executable, so the runner is opt-in per
    # repository rather than opt-out: `verify: enabled`, written once and
    # deliberately, instead of every caller remembering a flag.
    #
    # Disabled is never silent (ADR-0147): `reg verify` still prints every
    # command with its record id and names this key. Nothing else reads it --
    # lint, the pre-commit gate and the retrieval hook never run a check under
    # either value.
    "verify": "disabled",
    # Seconds before `reg verify` kills a check and reads it as UNEVALUABLE.
    # A property of the repository's CHECKS, which is why it lives here: a
    # registry whose checks run test suites needs longer than a grep does, and
    # while this was a CLI default alone only a caller who knew to pass
    # --timeout got an answer from them (TODO-0344). --timeout still wins.
    "verify_timeout": "30",
    # How many checks `reg verify` runs at once. 1 is serial, the default: two
    # checks that each run a test suite can contend for a lock or a port, and
    # whether this repository's checks tolerate that is its own call to make
    # (TODO-0437). --jobs still wins.
    "verify_jobs": "1",
}


class _NullLock:
    """What `allocation_lock` returns when it cannot lock. Enters and exits."""

    def __enter__(self) -> "_NullLock":
        return self

    def __exit__(self, *exc: object) -> bool:
        return False


def allocation_lock(root: str):
    """Serialise load -> allocate -> write across reg processes in ONE worktree.

    `next_number` is `max(on disk) + 1`, derived by scanning, and `Store.write`
    cannot catch a duplicate: `os.link` refuses a duplicate FILENAME, and two
    records with different titles have different slugs, so both land. Measured
    2026-09-17, over two runs: six concurrent `reg new` produced six records
    carrying ONE or TWO distinct ids between them -- 6x0001 in one run,
    4x0001 + 2x0002 in the other. The width is the race, not a bad reading.

    THE LOCK MUST BE TAKEN BEFORE `Store.load()`, not around `next_number`.
    The count comes from a snapshot read at load time, so two processes that
    each loaded first and locked second would serialise perfectly and still
    allocate from two stale snapshots.

    The lock is `root` ITSELF, opened read-only, because a root is the one
    thing every repository reg allocates in is guaranteed to have. `.reg/` was
    the first choice and is WRONG: a git repository that was never `reg init`ed
    is fully supported -- `find_repo_root` treats a git root as its own root
    and `Config.load` returns defaults -- so `reg new` allocates there with no
    `.reg/` on disk. Locking it meant `os.open` failed, the no-op was conceded,
    and the race was intact in exactly that configuration. Measured
    2026-09-17, before this was `root`: six concurrent `reg new` in an
    uninitialised repository produced six records that all claimed 0001.

    `.reg/config` was the other candidate and is wrong for an unrelated reason
    worth keeping: `Config.dump` writes it through `atomic_write_text`, whose
    `os.replace` swaps the inode, so a lock held on the old one excludes
    nobody. A directory is not replaced by a rename, which is why both
    candidates here are directories.

    This is the CLONE problem's sibling, not a replacement for it. ADR-0272
    answers two machines, with the three-stage gate and
    `reg renumber --collisions`; both stay exactly as they are.

    NOT REENTRANT: a nested take DEADLOCKS, and the hang is unbounded. Each
    call does its own `os.open(root)`, so the two `flock`s sit on separate open
    file descriptions of the same inode and `LOCK_EX` conflicts with itself --
    the inner `with` never completes. Measured 2026-09-17. Nothing nests today:
    the three wrapped commands (`new`, `import`, `renumber`) are reached only
    from `set_defaults(func=...)`, one per process. A caller that wants the
    collision repair from inside an allocation must NOT nest it -- release the
    lock and re-enter, or call the unwrapped `_cmd_renumber_locked` body while
    already holding this. A `_held` reentrancy flag is deliberately NOT the
    answer: it would turn this hang into a second allocator running unlocked
    inside the critical section, which is the collision the lock exists to
    prevent. A hang is loud; a silent duplicate id is not.
    """
    try:
        import fcntl
    except ImportError:  # @reg FLBK-0304
        return _NullLock()
    try:
        fd = os.open(root, os.O_RDONLY)
    except OSError:  # @reg FLBK-0304
        return _NullLock()

    class _Lock:
        def __init__(self) -> None:
            self._fd = fd

        def __enter__(self) -> "_Lock":
            # Blocking, deliberately. A caller that refused on contention would
            # turn a race into a failure for the loser, which is worse than the
            # collision: `reg new` is not on any hot path and waiting is free.
            try:
                fcntl.flock(self._fd, fcntl.LOCK_EX)
            except OSError:  # @reg FLBK-0304
                # ENOLCK on an export with no lock daemon, EINTR on a signal
                # Python did not retry. `main` catches three exception types
                # and none of them is this, so letting it out would turn a
                # missing lock into an uncaught traceback AND leak the fd --
                # a harder failure than the unlocked allocation it replaces.
                # Degrade to exactly that, which FLBK-0304 describes.
                os.close(self._fd)
                self._fd = None
            except BaseException:
                # Anything that is NOT OSError propagates, and the fd has to be
                # closed here: `__enter__` raised, so Python never calls
                # `__exit__` and the descriptor would leak. `BaseException` is
                # the right width because the reachable case is not an error at
                # all -- PEP 475 retries a blocking `flock` across EINTR, so a
                # Ctrl-C while waiting arrives as `KeyboardInterrupt` out of
                # this call. Measured 2026-09-17: one leaked descriptor before
                # this branch existed. The status quo is preserved exactly --
                # the exception still escapes, unlike the OSError branch above,
                # which degrades to unlocked.
                os.close(self._fd)
                self._fd = None
                raise
            return self

        def __exit__(self, *exc: object) -> bool:
            if self._fd is None:
                return False
            try:
                fcntl.flock(self._fd, fcntl.LOCK_UN)
            except OSError:
                pass
            finally:
                os.close(self._fd)
                self._fd = None
            return False

    return _Lock()


def _norm_dir(path: str) -> str:
    """One spelling for a configured record directory.

    `docs/registry/`, `./docs/registry` and `docs/registry` name the same
    directory and compared unequal, which is not cosmetic: `dir_for_kind`
    returns this string and the `wrong-dir` lint rule compares it against the
    dirname of a record's path. So `reg init --record-dir docs/registry/` wrote
    every record to the right place and then reported each one as misfiled --
    `belongs in docs/registry//, found in docs/registry` -- with nothing on
    disk to correct.

    `anchors.norm_rel` is the repo's normaliser (`./` and `os.sep`); the
    trailing separator is stripped here on top of it, because a repo-relative
    path elsewhere in this tool never carries one.

    A path that normalises AWAY -- `./`, `.`, `/` -- comes back as ``""``, and
    what that means is the caller's to decide: `record_dirs` reads it as the
    repo root and spells it ".", `adr_dir` reads an absent key as "no ADR
    directory". Deciding it here would conflate the two.
    """
    return anchors.norm_rel(path).rstrip("/")


class Config:
    def __init__(self, data: dict | None = None) -> None:
        merged = dict(DEFAULT_CONFIG)
        merged.update(data or {})

        def _str_list(key: str) -> list[str]:
            """A list-valued key as a list of strings, whatever it was written as.

            `merged` is seeded from DEFAULT_CONFIG, so the key is always there
            and a per-call default would be a second, unmaintained copy of it --
            the shape that let `marker_exclude` and `field_budget_fields` each
            carry their own spelling of a default DEFAULT_CONFIG already gives.
            A KeyError here means a key was added to `Config` and not to
            DEFAULT_CONFIG, which is a bug worth hearing about at once.

            A scalar is accepted as a one-item list: the header subset renders a
            single-item list as a scalar, so a config round-tripped through it
            comes back the other shape.
            """
            raw = merged[key]
            return [str(x) for x in raw] if isinstance(raw, list) else [str(raw)]

        def _int(key: str) -> int:
            """A budget that is WRITTEN and unreadable is refused, never guessed.

            The reverse of the policy this carried until 2026-09-18, which
            returned the default silently and appended no note at all. The cost
            of that was measured on this repository: `.reg/config` sets
            `hook_budget: 8000`, doubled from the shipped 4000 under six lines
            of comment recording the measurement that justified it. Type `8ooo`
            and the tuning was gone -- retrieval quietly ran at 4000, and
            `reg doctor` printed "parsed with every key understood" over it,
            because that check reads `Config.notes` and this helper produced
            none. A number nobody wrote is the one answer these keys must not
            have; the same reasoning as `schema:` below.

            An ABSENT key is untouched and still takes its default, because
            `merged` is seeded from DEFAULT_CONFIG and every default there
            parses. That is the documented path for every registry that
            configures none of these, and it is not what is being refused --
            saying nothing is not the same as saying something unreadable.
            `0` still disables the cap.

            THE COST BEING ACCEPTED: a malformed budget now refuses on the hook
            path too, so a typo in one of these takes retrieval down until it is
            fixed, where before it degraded to the default. That is the trade
            the owner chose on 2026-09-18 -- a refusal naming the key is read
            and fixed in one edit; a silent revert is not read at all. It is
            bounded twice over: these five keys are optional, so a registry
            that writes none of them cannot reach this branch, and `reg hook`
            already catches anything raised under it -- the edit still succeeds
            at exit 0, with one line naming the FrontmatterError and telling the
            reader to run `reg query --file` themselves. So retrieval degrades
            LOUDLY rather than stopping, which is the shape the old docstring
            said it was avoiding and the hook had in fact had all along.

            No `fallback` parameter any more, for the reason `_str_list` gives
            one line up: the only value it could have returned is the one
            DEFAULT_CONFIG already holds, and now that it is unreachable it
            would be a second, unmaintained copy of a default -- exactly the
            shape that let `marker_exclude` and `field_budget_fields` each
            carry their own spelling of one.
            """
            raw = merged[key]
            try:
                return int(str(raw))
            except (TypeError, ValueError):
                raise frontmatter.FrontmatterError(
                    f"{key}: {str(raw)!r} is not a whole number. A retrieval "
                    f"budget is declared, never guessed: write a number of "
                    f"bytes or items in {CONFIG_PATH} (for example "
                    f"`{key}: {DEFAULT_CONFIG[key]}`), or remove the key to "
                    f"take the default.") from None

        # Before `record_dirs`, which is the first thing here that can note.
        self.notes: list[str] = []
        # An entry that normalises away -- `./`, `.`, `/` -- named the repo
        # ROOT, and `reg init --record-dir ./` really wrote `- ./`, so this is
        # a live config and not a hypothetical. It becomes ".", the spelling
        # `norm_rel` leaves alone.
        #
        # It must not be DROPPED. Back when `dir_for_kind` carried its own
        # literal "docs/registry" fallback and `all_dirs` did not, dropping
        # made the two disagree: `reg new` wrote into a directory
        # `Store.load` never walked, both records were handed FLBK-0001, and
        # `reg lint` reported "0 record(s), no findings" over the collision.
        # Nor may it be REFUSED -- a config that worked yesterday has to keep
        # working after an upgrade.
        #
        # An empty LIST falls back to the default here rather than in
        # `dir_for_kind`, which is why that one no longer has a fallback at
        # all: the two cannot disagree if only one exists. A fallback that
        # lives only in `dir_for_kind` names a directory `all_dirs` does not
        # list, which is the same invisible-collision shape one line up. The
        # header subset has no empty-list spelling, so this is reachable only
        # from Python -- but an invariant with one hole is not an invariant.
        #
        # It is NOTED, since 2026-09-18. The fallback itself is right and stays;
        # what was wrong is that it happened in silence, so a caller that built
        # a Config with no record dirs got `docs/registry` and nothing anywhere
        # said the list it passed had been replaced. `reg doctor` reads these
        # notes, which is the one place such a substitution becomes visible.
        self.record_dirs: list[str] = [
            _norm_dir(x) or "." for x in _str_list("record_dirs")
        ]
        if not self.record_dirs:
            self.record_dirs = list(DEFAULT_CONFIG["record_dirs"])
            self.notes.append(
                "record_dirs: the list is empty; using "
                f"{', '.join(DEFAULT_CONFIG['record_dirs'])}")
        # `adr_dir` is the asymmetric one: an ABSENT key is the documented "no
        # ADR directory" state, so "" stays "". Only a key that spells out the
        # root becomes ".".
        raw_adr = str(merged["adr_dir"] or "")
        self.adr_dir: str = (_norm_dir(raw_adr) or ".") if raw_adr.strip() else ""
        # Inside the repository, or refused (ADR-0347): `reg new` writes into
        # these directories and `renumber --rewrite` edits files there, so a
        # committed `record_dirs: [../x]` would have them change files outside
        # the checkout, and lint read those records as clean.
        for key, d in [("record_dirs", d) for d in self.record_dirs] + [("adr_dir", self.adr_dir)]:
            if d and (os.path.isabs(d) or d == ".." or d.startswith("../")):
                raise frontmatter.FrontmatterError(
                    f"{key}: {d!r} is outside the repository; a record directory is a "
                    "path relative to the repository root, inside it")
        self.langset: str = str(merged["langset"])
        self.langset_ext: dict[str, str] = {}
        for entry in _str_list("langset_ext"):
            ext, sep, name = entry.partition("=")
            ext, name = ext.strip().lower(), name.strip()
            if not sep or not ext.startswith(".") or len(ext) < 2 or not name:
                self.notes.append(f"langset_ext: {entry!r} is not '<.ext>=<langset>'; ignored")
                continue
            self.langset_ext[ext] = name
        self.langset_comment: dict[str, tuple[str, ...]] = {}
        for entry in _str_list("langset_comment"):
            name, sep, opener = entry.partition("=")
            name, opener = name.strip(), opener.strip()
            if not sep or not name or not opener:
                self.notes.append(f"langset_comment: {entry!r} is not '<langset>=<opener>'; ignored")
                continue
            self.langset_comment[name] = self.langset_comment.get(name, ()) + (opener,)
        self.langset_file: dict[str, str] = {}
        for entry in _str_list("langset_file"):
            pattern, sep, name = entry.partition("=")
            pattern, name = pattern.strip(), name.strip()
            if not sep or not pattern or "/" in pattern or not name:
                self.notes.append(f"langset_file: {entry!r} is not '<basename glob>=<langset>'; ignored")
                continue
            self.langset_file[pattern] = name
        self.langset_shebang: dict[str, str] = {}
        for entry in _str_list("langset_shebang"):
            needle, sep, name = entry.partition("=")
            needle, name = needle.strip(), name.strip()
            if not sep or not needle or not name:
                self.notes.append(f"langset_shebang: {entry!r} is not '<interpreter>=<langset>'; ignored")
                continue
            self.langset_shebang[needle] = name
        self.languages = langset_mod.apply_config(
            self.langset_ext, self.langset_comment, self.langset_file, self.langset_shebang)
        self.marker_exclude: list[str] = _str_list("marker_exclude")
        # A written key REPLACES the default, as `marker_exclude` does: a repo
        # that lists its own exclusions restates the shipped ones, and `init`
        # writes them out so there is a line to extend rather than a default
        # to know about.
        self.scan_exclude: list[str] = _str_list("scan_exclude")
        self.skip_dirs: list[str] = []
        for item in _str_list("skip_dirs"):
            name = str(item).strip()
            if (not name or name in (".", "..") or "/" in name or "\\" in name
                    or any(ch in name for ch in "*?[")):
                raise frontmatter.FrontmatterError(
                    "skip_dirs entries must be exact directory names, not paths or globs"
                )
            if name not in self.skip_dirs:
                self.skip_dirs.append(name)
        # No validation beyond "make it a list of strings". Unlike skip_dirs,
        # which names a directory and can therefore be spelled in a way that
        # matches nothing, this is a plain denylist of command words: a name
        # that matches nothing removes nothing, which is visible on the next
        # run and costs the reader one extra proposal.
        self.tool_ignore: list[str] = _str_list("tool_ignore")
        self.render_targets: list[str] = _str_list("render_targets")
        self.render_define: dict = {}
        for entry in _str_list("render_define"):
            name, target = render_mod.parse_define(entry)
            if name is None:
                self.notes.append(f"render_define: {entry!r} {target}; ignored")
                continue
            self.render_define[name] = target
        self.hook_budget: int = _int("hook_budget")
        self.field_budget: int = _int("field_budget")
        self.body_budget: int = _int("body_budget")
        self.hook_field_cap: int = _int("hook_field_cap")
        self.hook_min_per_file: int = _int("hook_min_per_file")
        self.hook_max_paths: int = max(0, _int("hook_max_paths"))
        # Parsed apart from `_int`: its refusal speaks of retrieval budgets, and
        # this is a timeout. Same policy (ADR-0347) -- written and unreadable is
        # refused by name, never replaced by the default -- plus one rule `_int`
        # does not need: zero or less is refused too. `0` disables the budget
        # caps above, but a timeout of 0 would make every check UNEVALUABLE and
        # there is no "no timeout" value to mean instead; the runner has no
        # other guard against a check that hangs.
        raw_timeout = str(merged["verify_timeout"]).strip()
        try:
            self.verify_timeout: int = int(raw_timeout)
        except ValueError:
            self.verify_timeout = 0
        if self.verify_timeout <= 0:
            raise frontmatter.FrontmatterError(
                f"verify_timeout: {raw_timeout!r} is not a positive whole number of "
                f"seconds. Write one in {CONFIG_PATH} (for example "
                f"`verify_timeout: {DEFAULT_CONFIG['verify_timeout']}`), or remove the "
                f"key to take the default.")
        # Same refusal, same reason: a written value that is not a positive
        # whole number would otherwise run serially while saying nothing.
        raw_jobs = str(merged["verify_jobs"]).strip()
        try:
            self.verify_jobs: int = int(raw_jobs)
        except ValueError:
            self.verify_jobs = 0
        if self.verify_jobs <= 0:
            raise frontmatter.FrontmatterError(
                f"verify_jobs: {raw_jobs!r} is not a positive whole number. Write one in "
                f"{CONFIG_PATH} (for example `verify_jobs: 4`), or remove the key to "
                f"run checks one at a time.")
        # Refused, not noted: a name dropped from the list would turn every
        # record that has it into a lint error blaming the record (ADR-0347).
        self.areas: list[str] = []
        for name in _str_list("areas"):
            problem = ("is there twice" if name in self.areas
                       else "is reserved for the records without an area" if name == NO_AREA
                       else "" if AREA_RE.fullmatch(name)
                       else "is not lowercase letters, digits and hyphens")
            if problem:
                raise frontmatter.FrontmatterError(
                    f"areas: {name!r} {problem}. Correct the entry in {CONFIG_PATH}, or "
                    f"remove it.")
            self.areas.append(name)
        # A misspelt disposition here retires nothing, which is visible in the
        # next hook output; refusing the config instead would take the whole
        # retrieval layer down over a typo in a display policy.
        self.hook_hide_dispositions: list[str] = _str_list("hook_hide_dispositions")
        self.field_budget_fields: list[str] = _str_list("field_budget_fields")
        # An unknown value is treated as the default rather than refused, for
        # the reason every other display-policy key here is: this config is
        # parsed on every prompt by the hook, and a typo in an allocation
        # policy must not take the retrieval layer down. `refs` is the safe
        # direction to guess -- it only ever raises the number handed out.
        self.allocate_from: str = str(merged["allocate_from"]).strip().lower() or "refs"
        if self.allocate_from not in ("refs", "local"):
            self.notes.append(
                f"allocate_from: {self.allocate_from!r} is not 'refs' or 'local'; "
                "using 'refs'")
            self.allocate_from = "refs"
        # What the FILE says, kept apart from what this process will use, and
        # the value `dump()` serialises. One `Config` both reads the effective
        # policy and builds the config `reg init` writes, so serialising the
        # effective one turned an exported `REG_ALLOCATE_FROM=local` into a
        # checked-in `allocate_from: local` key -- the exact diff the override
        # exists to avoid, arriving through the override.
        self.allocate_from_configured: str = self.allocate_from
        # An environment override, read AFTER the file, for a caller that
        # allocates inside a worktree it does not own -- `reg bench` -- and must
        # not edit that repository's config to do it: the edit would show up as
        # a diff in the very tree being measured. Same tolerance as the file
        # value, for the same reason: an unknown spelling is noted and changes
        # nothing.
        env_alloc = os.environ.get("REG_ALLOCATE_FROM", "").strip().lower()
        if env_alloc in ("refs", "local"):
            self.allocate_from = env_alloc
        elif env_alloc:
            self.notes.append(
                f"REG_ALLOCATE_FROM={env_alloc!r} is not 'refs' or 'local'; ignored")
        # Only `off` is read; everything else, a typo included, is `auto`, and
        # unlike `allocate_from` it is not noted (ADR-0470).
        self.tools_mode: str = (
            "off" if str(merged["tools"]).strip().lower() == "off" else "auto")
        # The same asymmetry as `tools`, pointing the other way: the answer a
        # typo must never produce by accident is the one that RUNS commands, so
        # anything but the exact word `enabled` leaves `reg verify` printing.
        # Unlike `tools` it is also NOTED, as `allocate_from` is: a misspelt
        # `enabled` is a repository that asked for the runner and did not get
        # it, and the only symptom is output that looks like the default.
        raw_verify = str(merged["verify"]).strip().lower()
        self.verify_mode: str = "enabled" if raw_verify == "enabled" else "disabled"
        if raw_verify and raw_verify not in ("enabled", "disabled"):
            self.notes.append(
                f"verify: {raw_verify!r} is not 'enabled' or 'disabled'; "
                "using 'disabled'")
        # An ABSENT key reads as "this reg's own schema", so every registry that
        # predates the key keeps working untouched. Anything WRITTEN is refused
        # unless this reg can honour it -- a higher number, or a value that is
        # not a number at all. Refused rather than noted, because every record
        # this reg would go on to read may be misparsed -- a note would scroll
        # past above output that looks ordinary.
        raw_schema = str(merged["schema"]).strip()
        try:
            declared = int(raw_schema)
        except ValueError:
            # REFUSED, not assumed. This noted the fault and carried on with
            # SCHEMA_VERSION until 2026-09-18, which is the one shape this key
            # must not have: the whole point of the gate is to say which schema
            # the registry was WRITTEN against, and a reg that invents that
            # number on the author's behalf has answered its own question. The
            # note then scrolled past above output that looked ordinary --
            # `reg doctor` printed "record schema 1 matches this reg" over it.
            # An ABSENT key still reads as this reg's own, and deliberately so:
            # that is the compatibility path for every registry predating the
            # key, and saying nothing is not the same as saying something
            # unreadable. Same shape as the higher-schema refusal below, and as
            # `skip_dirs` above -- this file already knows how to refuse.
            raise frontmatter.FrontmatterError(
                f"schema: {raw_schema!r} is not an integer. The record schema is "
                f"declared, never guessed: write `schema: {SCHEMA_VERSION}` in "
                f"{CONFIG_PATH}, or remove the key to read as whatever reg is "
                f"running.")
        if declared > SCHEMA_VERSION:
            raise frontmatter.FrontmatterError(
                f"this registry declares record schema {declared}, but this reg "
                f"reads schema {SCHEMA_VERSION}. Upgrade reg (or pin the "
                f"v* tag the registry was written against); reading it "
                f"with this one could misparse every record.")
        self.schema: int = declared

    @property
    def all_dirs(self) -> list[str]:
        """Every record directory, normalised, each named once.

        Deduped AFTER `_norm_dir`, which is the only order that works: an
        `adr_dir: docs/adr/` beside a `record_dirs: [docs/adr]` is one
        directory spelled two ways, and comparing the raw strings listed it
        twice. `reg init` then wrote its README twice over, and every consumer
        that reports over this list double-counted.
        """
        dirs: list[str] = []
        for d in self.record_dirs + [self.adr_dir]:
            if d and d not in dirs:
                dirs.append(d)
        return dirs

    def dir_for_kind(self, kind_name: str) -> str:
        if kind_name == "decision" and self.adr_dir:
            return self.adr_dir
        # No empty-list guard: __init__ falls the whole config back to
        # DEFAULT_CONFIG's record_dirs, so this list is never empty.
        return self.record_dirs[0]

    @classmethod
    def load(cls, root: str) -> "Config":
        path = os.path.join(root, CONFIG_PATH)
        if not os.path.isfile(path):
            return cls()
        # `fenced=False`: `.reg/config` is a bare header, so its first line is
        # line 1 and not line 2. Read through the record path, every error it
        # reported named the line ABOVE the fault -- which in a file that is
        # mostly commented-out examples is a comment, and sends the reader
        # looking at the one line that cannot be wrong. `parse_file` still
        # tolerates a fenced file, so a config pasted out of a record reads.
        meta, _body = frontmatter.parse_file(path, fenced=False)
        cfg = cls(meta)
        # A DECLARED record directory that is not on disk is refused here, and
        # the two halves of that sentence are both load-bearing.
        #
        # DECLARED: only a written key is checked. A repository
        # with no `.reg/config` at all returns above with the defaults, and one
        # that writes a config without this key is taking `docs/registry`
        # implicitly -- neither has claimed anything about disk, so neither is
        # refused. What is refused is a repository that names a directory and
        # does not have it, which is a claim that is simply untrue: `Store.load`
        # skips a record dir it cannot find, so the symptom was `0 record(s), no
        # findings` at exit 0 -- a registry reporting itself clean because reg
        # never looked anywhere. One mistyped path and the gate reads green.
        #
        # HERE, not in `__init__`, and that is not an accident of where `root`
        # happens to be available. `__init__` answers "what does this config
        # mean", a question with no filesystem in it, and three callers rely on
        # that: `reg init` builds a Config to RENDER the file it is about to
        # write, before it creates the directories (they are made from
        # `cfg.all_dirs` further down `cmd_init`, so a check in `__init__` would
        # make `reg init` refuse to initialise anything); `lint` builds
        # `Config()` over scratch trees; and `tests/test_reg_records_gate.sh` asks
        # ten spellings of `record_dirs` what they normalise to, over
        # directories that exist nowhere. `load` is the only entry that is
        # reading a real repository's file, so it is the only one that can ask
        # about a real repository's disk.
        #
        # `adr_dir` is checked the same way, since 2026-09-18, and the thing
        # that makes it the same case is the FAILURE rather than the key:
        # `Store.load` walks `all_dirs` and skips what it cannot find, so a
        # mistyped `adr_dir` loses every decision record with no more noise
        # than a mistyped `record_dirs` lost every other kind. The argument
        # for leaving it alone was that an absent ADR directory is a
        # documented state -- and it is, but the state is spelled `adr_dir:`
        # with nothing after it, which is a THIRD case and is why the test
        # below is on the written value rather than on the key. Absent key,
        # default, unchecked; empty value, no ADR directory, nothing to
        # check; a named directory that is not there, refused.
        #
        # `reg init` creates `cfg.all_dirs`, so nothing this tool produces can
        # trip it. What tripped were two fixtures that hand-wrote a config
        # declaring `docs/adr` beside a tree holding only `docs/registry`;
        # they now create the directory they declare, which is what every
        # registry reaching this line already did.
        declared = []
        if isinstance(meta, dict):
            if "record_dirs" in meta:
                declared += [("record_dirs", rel) for rel in cfg.record_dirs]
            # `.strip()`, not `in meta`: `adr_dir: ''` is the supported "run
            # without one" and reaches here as "", which names no directory
            # to be wrong about.
            if str(meta.get("adr_dir") or "").strip() and cfg.adr_dir:
                declared.append(("adr_dir", cfg.adr_dir))
        for key, rel in declared:
            if not os.path.isdir(os.path.join(root, rel)):
                reads = ("Records are read from the directories"
                         if key == "record_dirs" else
                         "Decision records are read from the directory")
                raise frontmatter.FrontmatterError(
                    f"{key}: {rel!r} is not a directory in this "
                    f"repository. {reads} "
                    f"{CONFIG_PATH} names: create it (`mkdir -p {rel}`), "
                    f"correct the entry, or remove the key to take the "
                    f"default -- reg will not quietly read from somewhere "
                    f"else and report the registry clean.")
        return cfg

    def dump(self) -> str:
        data = {
            "schema": str(self.schema),
            "record_dirs": self.record_dirs,
            "adr_dir": self.adr_dir,
            "langset": self.langset,
            "hook_budget": str(self.hook_budget),
        }
        # The langsets this repository registered, written back in the shape
        # their keys take. Before scan_exclude, so marker_exclude stays the last
        # key; omitted until non-empty, for the same reason skip_dirs is below.
        if self.langset_ext:
            data["langset_ext"] = [f"{ext}={name}"
                                   for ext, name in self.langset_ext.items()]
        if self.langset_comment:
            data["langset_comment"] = [f"{name}={opener}"
                                       for name, openers in self.langset_comment.items()
                                       for opener in openers]
        if self.langset_file:
            data["langset_file"] = [f"{pat}={name}" for pat, name in self.langset_file.items()]
        if self.langset_shebang:
            data["langset_shebang"] = [f"{needle}={name}"
                                       for needle, name in self.langset_shebang.items()]
        # BEFORE marker_exclude, which stays the last key `init` writes:
        # extending a list by appending `  - x` to the file is a documented
        # move (tests/test_reg_records.sh), and it lands in whichever list
        # is last.
        data["scan_exclude"] = self.scan_exclude
        data["marker_exclude"] = self.marker_exclude
        # The frontmatter subset deliberately has no empty-list spelling. Omit
        # the optional key until it has a value rather than rendering a config
        # that its own parser refuses to read back.
        if self.skip_dirs:
            data["skip_dirs"] = self.skip_dirs
        if self.tool_ignore:
            data["tool_ignore"] = self.tool_ignore
        if self.areas:
            data["areas"] = self.areas
        if self.render_targets:
            data["render_targets"] = self.render_targets
        if self.render_define:
            data["render_define"] = [
                f"{name}={t.style}:{t.template if not t.per_record else t.directory + '/' + t.template}"
                for name, t in self.render_define.items()]
        # Written only when it is NOT the default, like the keys above: a
        # config that restates a default is a second copy of it to keep.
        # The configured value, never the effective one: an environment
        # override is transient by construction and must not be written to a
        # file (see `allocate_from_configured`).
        if self.allocate_from_configured != "refs":
            data["allocate_from"] = self.allocate_from_configured
        if self.tools_mode != "auto":
            data["tools"] = self.tools_mode
        # Written only when a repository has opted IN. `reg init` must not write
        # `verify: disabled`: a key that restates the default reads as a setting
        # somebody chose, and the one thing this key must stay is deliberate.
        if self.verify_mode == "enabled":
            data["verify"] = self.verify_mode
        if str(self.verify_timeout) != DEFAULT_CONFIG["verify_timeout"]:
            data["verify_timeout"] = str(self.verify_timeout)
        if str(self.verify_jobs) != DEFAULT_CONFIG["verify_jobs"]:
            data["verify_jobs"] = str(self.verify_jobs)
        # Checked for the same reason a record is: `.reg/config` is read back by
        # `Config.load` through this same parser, and a config it refuses takes
        # the whole tool down rather than one record.
        return frontmatter.dump_checked(data)


def tools_enabled(config: Config, root: str) -> bool:
    """Whether the external-tool subsystem should run for this repository:
    the manifest exists and the config does not say `tools: off`.

    The one answer, and what gates every `import tools` outside the `reg tool`
    commands (ADR-0270); those read `Config.tools_mode` directly, so `tool add`
    runs on a repo with no manifest yet and still refuses under `off`
    (ADR-0469). A module function because `Config` does not know its root.
    """
    return config.tools_mode != "off" and anchors.tools_manifest_exists(root)


def _is_git_dir(path: str) -> bool:
    """Whether ``<path>/.git`` is really a git repository.

    A bare ``os.path.exists`` is not enough. An EMPTY directory named ``.git``
    passes it, and one of those on a shared ``/tmp`` made every ``reg`` command
    run from a scratch directory treat ``/tmp`` as the repo -- walking twelve
    thousand entries and reading each one, which presents as a hang rather than
    as a wrong answer. A worktree or submodule records ``.git`` as a FILE, so
    both shapes count; a directory has to hold ``HEAD`` to be believed.
    """
    git = os.path.join(path, ".git")
    if os.path.isfile(git):
        return True
    return os.path.isdir(git) and os.path.exists(os.path.join(git, "HEAD"))


def find_repo_root(start: str | None = None) -> str | None:
    """The nearest ``.reg/config`` OR ``.git``, whichever comes first walking up.

    The NEAREST GIT ROOT BOUNDS THE SEARCH, and that is the whole point. The
    previous walk preferred an ancestor ``.reg/config`` and kept ``.git`` only
    as a fallback for the whole ascent, so a checkout nested inside a repository
    that HAS a registry was silently captured by it: from ``parent/child``, a
    record written about ``src/loaders.py`` was allocated out of the parent's
    counter and filed in the parent's record directory, where it anchors a path
    the parent does not contain and nothing in the child will ever retrieve it.

    A repository without its own ``.reg/config`` is still its own root; it just
    runs on ``Config``'s defaults, which is a working registry and not an error.
    ``reg init`` is how it gets an explicit one, not a precondition for having a
    root.

    Returns None only when neither marker is found all the way up.
    """
    cur = anchors.canonical(start or os.getcwd())
    while True:
        if os.path.isfile(os.path.join(cur, CONFIG_PATH)):
            return cur
        if _is_git_dir(cur):
            return cur
        parent = os.path.dirname(cur)
        if parent == cur:
            return None
        cur = parent


def resolve_root(explicit: str | None) -> str | None:
    """The root a command operates on. An explicit ``--root`` is AUTHORITATIVE.

    Searching upward from a supplied ``--root`` is the wrong shape: the flag is
    documented as "repository root", so a caller that names one and gets a
    silently different tree has been given a wrong answer, not a convenience.
    That is how a lint of an empty scratch directory became a scan of ``/tmp``.
    So a named root is used as given, or refused -- never replaced.
    """
    if explicit is not None:
        # An EMPTY --root is a caller bug, and refusing it is the same rule one
        # step further: `if explicit:` treated "" as "no root given" and fell
        # through to the upward search, so a script whose sandbox variable came
        # out empty ran against whatever repository its cwd happened to sit in.
        # That is not hypothetical -- tests/test_reg_tools.sh did it and wrote
        # its fixture tools into THIS repo's .reg/tools. argparse gives None for
        # an absent flag and "" for `--root ""`, so the two are distinguishable
        # and only the second is an error.
        if not explicit.strip():
            return None
        cur = anchors.canonical(explicit)
        if os.path.isfile(os.path.join(cur, CONFIG_PATH)) or _is_git_dir(cur):
            return cur
        return None
    return find_repo_root(os.getcwd())


class StoreError(Exception):
    """A write that was refused because it would have destroyed something.

    Distinct from ``LoadError``: that one reports a file this tool could not
    READ and keeps going. This one is raised instead of clobbering a file it
    was never asked to replace, and the caller turns it into a refusal.
    """


class LoadError(Exception):
    """A record file that could not be parsed at all. Carries its path."""

    def __init__(self, path: str, message: str) -> None:
        self.path = path
        self.message = message
        super().__init__(f"{path}: {message}")


def _opens_header(path: str) -> bool:
    """Whether a file's first line is a frontmatter fence.

    A record dir may share its directory with ordinary Markdown --
    `record_dirs: [docs]` beside `docs/reference.md`, or `--record-dir ./`
    beside CONTRIBUTING.md -- and loading those as records made every one a
    parse error that blocked `reg new` and lint. A file is passed over only
    when NEITHER its name carries an id NOR it opens like a record: a record
    misnamed by hand still loads, so lint can name it and its number counts.
    """
    try:
        with open(path, encoding="utf-8") as fh:
            return fh.readline().strip() == frontmatter.DELIM
    except (OSError, UnicodeDecodeError):
        return True   # unreadable: load it, so the load reports why


class Store:
    def __init__(self, root: str, config: Config | None = None) -> None:
        self.root = anchors.canonical(root)
        self.config = config or Config.load(self.root)
        # Config refuses `../x` and `/x` by their text (ADR-0347); the tree can
        # spell the same escape with a committed symlink, `docs/registry ->
        # /elsewhere`, and `reg new` and `renumber --rewrite` would then write
        # there. Resolved here, where the root is known, before anything reads
        # or writes (TODO-0584). A link that stays inside is fine.
        for key, d in ([("record_dirs", d) for d in self.config.record_dirs]
                       + [("adr_dir", self.config.adr_dir)]):
            if not d:
                continue
            real = anchors.canonical(os.path.join(self.root, d))
            if os.path.commonpath([real, self.root]) != self.root:
                raise frontmatter.FrontmatterError(
                    f"{key}: {d!r} leads outside the repository, to {real}, through a "
                    "symbolic link; a record directory must resolve inside the checkout")
        self.records: list[Record] = []
        self.errors: list[LoadError] = []
        # Every "PREFIX-NNNN" this store SAW on a filename, whether or not the
        # file behind it parsed. The counter reads this as well as the records,
        # so a file it cannot open still holds its number.
        self.filename_numbers: set[int] = set()
        # The same claim with the file that made it: number -> [relpath]. The
        # counter only ever needed the numbers, but the collision repair needs
        # to NAME the file it cannot move -- a twin whose `id:` line is
        # unreadable holds the number without appearing in `records`, so
        # reporting the group without it would read as a complete repair.
        self.filename_paths: dict[int, list[str]] = {}
        # What the last ref-consulting allocation had to report, or None when
        # it had nothing to say. Set by `next_number(consult_refs=True)` and
        # read by `ref_notices`; a store that never allocates never touches it.
        self.last_ref_notice: str | None = None
        # The external-tool manifest: empty when none is declared, distinct from
        # `tool_errors` (lines that could not be read). A bare `list`, since
        # naming ToolSpec would import the subsystem (ADR-0270).
        self.tools: list = []
        self.tool_errors: list[str] = []
        self._by_number: dict[int, list[Record]] = {}
        # Records removed by `reg retire` (`.reg/tombstones`). Their numbers stay
        # taken: `next_number` reads them, and a citation of one still resolves.
        self.tombstones: list[tombstones_mod.Tombstone] = []
        self.tombstone_errors: list[tuple[int, str]] = []

    # -- loading ---------------------------------------------------------

    def load(self) -> "Store":
        """Every record under every record directory, at ANY depth.

        The listing is recursive because the filename carries the id and the
        depth carries nothing: a repo that files last year's records under
        ``docs/registry/2026/`` has not stopped having them. A flat
        ``os.listdir`` made those records invisible to the counter while they sat
        in git, so their numbers were re-issued to new records -- the one failure
        mode this whole module is arranged to prevent (ADR-0246).

        Junk trees are honoured here for the same reason they are honoured on
        the anchor side, and through the SAME function: ``effective_skip_dirs``
        unions the built-in set (``.git``, ``node_modules``, ``__pycache__``,
        ...) with the repo's extra names. Pruning against ``config.skip_dirs``
        alone read only the repo's half, so a record vendored into
        ``node_modules/`` was loaded and counted while the anchor side could
        not see it -- the two halves disagreeing about what exists.

        Each repo-relative path is loaded at most once. ``all_dirs`` may nest --
        ``reg init --record-dir docs`` writes ``record_dirs: [docs]`` beside the
        default ``adr_dir: docs/adr`` -- and a recursive walk then reaches every
        ADR from both, which lint reports as a blocking ``duplicate-id`` naming
        one file twice. The guard belongs here rather than in ``Config``: the
        overlap is a property of the traversal, and a config that nests two
        record dirs is legitimate.
        """
        # One line, opt-in, to stderr: the only way a test can assert that a
        # code path did NOT read the store. `reg hook` returns before this for
        # a payload naming nothing in the repository, and "it exited 0" cannot
        # tell that apart from "it loaded 200 records and found none".
        if os.environ.get("REG_TRACE_LOAD"):
            print(f"reg: store loaded {self.root}", file=sys.stderr)
        self.records, self.errors, self._by_number = [], [], {}
        self.filename_numbers = set()
        self.filename_paths = {}
        skipped = anchors.effective_skip_dirs(self.config.skip_dirs)
        seen: set[str] = set()
        for rel_dir in self.config.all_dirs:
            abs_dir = os.path.join(self.root, rel_dir)
            if not os.path.isdir(abs_dir):
                continue
            for dirpath, dirnames, filenames in os.walk(abs_dir):
                dirnames[:] = sorted(d for d in dirnames if d not in skipped)
                rel_sub = os.path.relpath(dirpath, self.root)
                for name in sorted(filenames):
                    if not name.endswith(".md") or name.upper() == "README.MD":
                        continue
                    rel = anchors.norm_rel(os.path.join(rel_sub, name))
                    # The counter is fed inside the guard: a file seen twice must
                    # not reserve its number twice, or `filename_numbers` and the
                    # records it backstops would disagree about the same file.
                    if rel in seen:
                        continue
                    seen.add(rel)
                    if not record_mod.FILENAME_ID_RE.match(name) and not _opens_header(
                            os.path.join(self.root, rel)):
                        continue
                    self._note_filename_number(name, rel)
                    self._load_one(rel)
        for rec in self.records:
            self._by_number.setdefault(rec.number, []).append(rec)
        self.tombstones, self.tombstone_errors = tombstones_mod.load(self.root)
        # The manifest is loaded WITH the records, so every consumer sees one
        # snapshot. Imported only when the subsystem is live (ADR-0270).
        if tools_enabled(self.config, self.root):
            from . import tools as tools_mod
            self.tools, self.tool_errors = tools_mod.load_tools(self.root)
        return self

    def _note_filename_number(self, name: str, relpath: str) -> None:
        """Reserve the number a filename claims, before anything is parsed.

        Called for every ``.md`` seen, so a file whose frontmatter is a typo --
        the case that drops it out of ``self.records`` entirely -- still keeps
        the number written on its own name.

        ``relpath`` is kept beside the number because the two answer different
        questions: the counter asks "is this number taken", the collision
        repair asks "by WHICH file" -- and for the unparseable half of a
        duplicate that file is the only thing there is to report.
        """
        m = record_mod.FILENAME_ID_RE.match(name)
        if not m:
            return
        parsed = record_mod.parse_id(m.group(1))
        if parsed:
            self.filename_numbers.add(parsed[1])
            self.filename_paths.setdefault(parsed[1], []).append(relpath)

    def _load_one(self, relpath: str) -> None:
        full = os.path.join(self.root, relpath)
        try:
            meta = frontmatter.parse_file_meta(full)
        except frontmatter.FrontmatterError as exc:
            self.errors.append(LoadError(relpath, str(exc)))
            return
        except (OSError, UnicodeDecodeError) as exc:
            self.errors.append(LoadError(relpath, f"unreadable: {exc}"))
            return
        # HEADER NOW, BODY ON DEMAND. Three callers want the prose -- lint's
        # `unanchored-body-path`, `reg show`, and `write` on a record that was
        # loaded -- and none of them is the hot path this load runs on. See
        # record.DeferredBody. The reader closes over `full` rather than
        # re-deriving it, so a record whose `path` is reassigned by `write`
        # still reads the file it was loaded from.
        #
        # THE SAME THREE FAULTS THE LOAD ABOVE REPORTS, reported the same way
        # but later. The `except` above can no longer see a fault that lives in
        # the BODY: `parse_file_meta` stops at the closing fence, so an
        # undecodable byte past it arrives at first access instead -- and
        # "past it" is buffer-dependent, since reading the header line by line
        # pulls whole chunks. A bad byte at 131 still raises here, the same byte
        # at 20109 did not, which made lint's behaviour a property of
        # `TextIOWrapper`'s chunk size. So the deferred read converts all three
        # into `BodyUnreadable`, which carries the path and the same
        # "unreadable: ..." wording a LoadError does; lint renders it as the
        # same `parse-error` finding and keeps going. FrontmatterError joins the
        # pair because the file can also be REPLACED between the load and the
        # access, and a fence that has gone is that fault, not a new one.
        def _read_body(path: str = full, rel: str = relpath) -> str:
            try:
                return frontmatter.read_body(path)
            except (OSError, UnicodeDecodeError,
                    frontmatter.FrontmatterError) as exc:
                raise record_mod.BodyUnreadable(
                    rel, f"unreadable: {exc}") from exc

        # A STAT, NOT A READ. The hook's dedup has to know whether a record's
        # TEXT changed, and this load deliberately never reads the body; size
        # and mtime answer that without touching it. An unreadable stat is ""
        # -- the record still loads, it just never dedups.
        try:
            info = os.stat(full)
            stamp = "%d-%d" % (info.st_size, info.st_mtime_ns)
        except OSError:
            stamp = ""
        rec = Record(meta=meta, path=relpath, stamp=stamp,
                     body=record_mod.DeferredBody(_read_body))
        parsed = record_mod.parse_id(str(meta.get("id", "")))
        if parsed:
            rec.prefix, rec.number = (parsed[0] or ""), parsed[1]
        else:
            # Fall back to the filename so a record with a malformed id is still
            # loaded and REPORTED by the linter, rather than vanishing from it.
            # A record that disappears because its id is broken is the worst
            # outcome here: the lint would pass by knowing about less.
            m = record_mod.FILENAME_ID_RE.match(os.path.basename(relpath))
            from_name = record_mod.parse_id(m.group(1)) if m else None
            if from_name:
                rec.prefix, rec.number = (from_name[0] or ""), from_name[1]
        self.records.append(rec)

    # -- lookup ----------------------------------------------------------

    def ref_numbers(self, timeout: float = 5.0) -> tuple[set[int], str | None, bool]:
        """Numbers on every ref git can see. ``(numbers, note, scanned)``.

        Fetch first, so remote-tracking refs are fresh; a fetch that fails still
        leaves yesterday's origin/main worth reading, which is why the walk runs
        either way. Trees are deduplicated: fifty branches at one commit are one
        ls-tree. Every failure is a NOTE, never an exception -- the caller falls
        back to the local maximum and says so. A repository with no remote is
        not a failure and gets no note: its refs on disk are all its refs.

        ``scanned`` is the third value because the two failures are not one.
        An empty set means nothing either way: a repository with no remote and
        no commits yet walks its refs SUCCESSFULLY and finds none, while a
        directory that is not a work tree could not look at all. Deriving the
        distinction from ``numbers`` reports the first as a fallback it is not.
        """
        # Function-scope on purpose: see the note on `import ast` in anchors.py.
        # `subprocess` is ~2 ms and only `reg new` walks git refs.
        import subprocess

        root = self.root
        # No git call here may reach a terminal. `reg new` is run by agents and
        # from hooks with no one watching: an HTTPS remote with no cached
        # credential otherwise prompts on /dev/tty -- which stdout/stderr pipes
        # do NOT cover, because git writes that prompt to the terminal directly
        # -- and stalls the allocation for the whole timeout with a password
        # question echoed into someone's transcript. Three belts: no stdin,
        # no terminal prompt, and an askpass that answers nothing.
        env = dict(os.environ)
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_ASKPASS"] = "true"

        def run(*args: str) -> str:
            out = subprocess.run(["git", "-C", root, *args], stdout=subprocess.PIPE,
                                 stderr=subprocess.PIPE, stdin=subprocess.DEVNULL,
                                 env=env, timeout=timeout, check=True)
            return out.stdout.decode("utf-8", "replace")

        try:
            if run("rev-parse", "--is-inside-work-tree").strip() != "true":
                return set(), "not a git work tree", False
        except FileNotFoundError:
            # BEFORE the OSError arm below, which it is a subclass of. git is an
            # optional dependency of `reg new` and of nothing else, so a machine
            # without it is a supported state -- but reporting that state as
            # "not a git work tree" sends the reader to look at a repository
            # that is fine, and hides the one thing they could install.
            return set(), "git not found", False
        except (OSError, subprocess.CalledProcessError, subprocess.TimeoutExpired):
            return set(), "not a git work tree", False
        note = None
        try:
            # `git fetch --all` in a repository with NO remote exits 0 in
            # silence, so the fetch is asked for only where there is something
            # to fetch from. NO NOTE in that branch, deliberately: with no
            # remote the refs on disk are all the refs there are, so the walk
            # below is COMPLETE and the caller was not degraded. A note here
            # printed one stderr line on every single `reg new` in a local-only
            # repository -- a permanent warning about nothing, which is the
            # wallpaper the budget ratchet exists to stop making. The note stays
            # for a fetch that FAILED or timed out, where refs on the remote may
            # hold numbers this walk cannot see.
            if run("remote").split():
                run("fetch", "--quiet", "--all")
        except subprocess.TimeoutExpired:
            note = f"fetch timed out after {timeout:g}s"
        except (OSError, subprocess.CalledProcessError) as exc:
            err = getattr(exc, "stderr", b"") or b""
            note = "fetch failed: " + (err.decode("utf-8", "replace").strip().splitlines()
                                       or ["?"])[0]
        numbers: set[int] = set()
        try:
            refs = run("for-each-ref", "--format=%(tree) %(refname)", "refs/heads", "refs/remotes")
            seen: set[str] = set()
            for line in refs.splitlines():
                tree = line.split(" ", 1)[0]
                if not tree or tree in seen:
                    continue
                seen.add(tree)
                # A path that does not exist in the tree prints nothing and
                # exits 0, so a branch from before the registry costs one call.
                names = run("ls-tree", "-r", "--name-only", tree, "--", *self.config.all_dirs)
                for name in names.splitlines():
                    m = record_mod.FILENAME_ID_RE.match(os.path.basename(name))
                    parsed = record_mod.parse_id(m.group(1)) if m else None
                    if parsed:
                        numbers.add(parsed[1])
                # A record retired on another branch is gone from its tree but
                # not from its tombstones: without these, a branch forked
                # before the retire reissues the number.
                if run("ls-tree", "--name-only", tree, "--",
                       tombstones_mod.TOMBSTONES_PATH).strip():
                    text = run("show", f"{tree}:{tombstones_mod.TOMBSTONES_PATH}")
                    found, errs = tombstones_mod.parse_text(text)
                    numbers.update(t.number for t in found)
                    if errs and not note:
                        note = (f"{tombstones_mod.TOMBSTONES_PATH} on a ref has "
                                f"{len(errs)} unreadable line(s)")
        except (OSError, subprocess.CalledProcessError, subprocess.TimeoutExpired) as exc:
            return set(), f"ref walk failed: {exc}", False
        return numbers, note, True

    def ref_notices(self) -> list[str]:
        """The one line the last ref-consulting allocation owes the caller, or none."""
        return [self.last_ref_notice] if self.last_ref_notice else []

    def taken_numbers(self) -> set[int]:
        """Every number this tree holds: parsed records, filenames seen, and tombstones.

        The one definition every allocator and mover reads -- `next_number`,
        `reg renumber` and `reg import` -- so a retired number is taken
        everywhere at once rather than in whichever one remembered it.
        """
        return ({r.number for r in self.records} | set(self.filename_numbers)
                | {t.number for t in self.tombstones})

    def next_number(self, consult_refs: bool = False) -> int:
        """Max number across every record directory (and, if asked, every ref), plus one.

        Over the records that PARSED *and* over every filename that was merely
        seen. The union is the point: maxing over parsed records alone hands the
        next writer a number that an unreadable file on disk already holds, and
        the collision is then invisible -- both files claim it and only one of
        them can be read to say so.

        A clone is the same collision one machine further out, which is what
        `consult_refs` answers: two checkouts of one remote both read `max + 1`
        off their own tree and both wrote it. Refs are advisory -- a scan that
        cannot run leaves the local answer untouched and a notice behind it.
        """
        numbers = list(self.taken_numbers())
        if consult_refs:
            found, note, scanned = self.ref_numbers()
            if not scanned:
                self.last_ref_notice = f"allocated from the local tree only ({note})"
            elif note:
                self.last_ref_notice = f"refs scanned without a fresh fetch ({note})"
            else:
                self.last_ref_notice = None
            numbers.extend(found)
        return max(numbers, default=0) + 1

    def get(self, token: str) -> list[Record]:
        """Resolve ``FLBK-0008`` or a bare ``0008`` to record(s).

        Resolution is by NUMBER; a supplied prefix only filters. That is what
        lets a marker written before a re-kind keep resolving.
        """
        parsed = record_mod.parse_id(token)
        if not parsed:
            return []
        prefix, number = parsed
        hits = list(self._by_number.get(number, []))
        if prefix:
            exact = [r for r in hits if r.prefix == prefix]
            if exact:
                return exact
        return hits

    def tombstone_for(self, token: str) -> "tombstones_mod.Tombstone | None":
        """The tombstone of a retired record, resolved like `get`: by number, prefix filtering."""
        parsed = record_mod.parse_id(token)
        if not parsed:
            return None
        prefix, number = parsed
        hits = [t for t in self.tombstones if t.number == number]
        if prefix:
            hits = [t for t in hits if t.id.split("-")[0] == prefix.upper()] or hits
        return hits[0] if hits else None

    def duplicates(self) -> dict[int, list[Record]]:
        return {n: rs for n, rs in self._by_number.items() if len(rs) > 1}

    def filename_paths_for(self, number: int) -> list[str]:
        """Every file whose NAME claims ``number``, parsed or not."""
        return list(self.filename_paths.get(number, []))

    def for_path(self, relpath: str) -> list[Record]:
        """Every record anchored to a path -- ALL kinds, deliberately.

        There is no kind filter on this path and there must not be one. Kind is a
        label for humans and reports; gating retrieval on it would make a
        mis-filed record invisible exactly when it matters, and mis-filing has to
        stay cheap.

        RETRIEVAL ORDER, in three tiers, NEWEST FIRST within each (ADR-0248):

        1. ``is_open``   -- still needs a human decision
        2. ``is_live_risk`` -- decided, but the degradation is still there
        3. everything else

        The reversal that matters is the third component. This sorted ASCENDING
        by number, so the OLDEST record in a file was detailed first and the
        newest was whatever a spent budget dropped -- which is backwards for
        retrieval, where recency is the best single proxy for relevance to the
        edit being made right now. The tiers come first because a decision that
        is not yet made outranks any settled one however recent.
        """
        rel = anchors.norm_rel(relpath)
        # for_anchor: retrieval is the anchoring question, so a record filed
        # against `.reg/config` is returned for it rather than swallowed by
        # the skip list that keeps `.reg` out of every SCAN.
        if anchors.path_is_skipped(rel, self.config.skip_dirs, for_anchor=True):
            return []
        hits = [r for r in self.records if anchors.record_matches_path(r.affects, rel)]
        hits.sort(key=lambda r: (not r.is_open, not r.is_live_risk, -r.number))
        return hits

    def narrow_to_lines(self, records, relpath: str, spans):
        """Split ``records`` for an edit of ``relpath`` that changed ``spans``
        (1-based inclusive line ranges) into ``(touched, elsewhere)``, in order
        (ADR-0524).

        A record naming no symbol in this file is touched by any edit of it. One
        that names symbols here is touched when a span overlaps one of them.
        Every doubt keeps the record: ``spans`` of None, a file with no resolver
        or that does not parse, a symbol the file no longer defines (lint's
        `bad-symbol` reports that). The hook must never go quiet on a guess.
        """
        rel = anchors.norm_rel(relpath)
        if not spans:
            return list(records), []
        here = {}
        for rec in records:
            names = [s.partition("::")[2].strip() for s in rec.symbols
                     if anchors.norm_rel(s.partition("::")[0].strip()) == rel]
            if names:
                here[rec.id] = names
        if not here:
            return list(records), []
        wanted = sorted({n for names in here.values() for n in names})
        ranges = anchors.symbol_ranges(os.path.join(self.root, rel), wanted)
        if ranges is None:
            return list(records), []

        def overlaps(name):
            return any(a <= e_end and e_start <= b
                       for a, b in ranges[name] for e_start, e_end in spans)

        touched, elsewhere = [], []
        for rec in records:
            names = here.get(rec.id)
            if (not names or any(n not in ranges for n in names)
                    or any(overlaps(n) for n in names)):
                touched.append(rec)
            else:
                elsewhere.append(rec)
        return touched, elsewhere

    # -- writing ---------------------------------------------------------

    def path_for(self, rec: Record) -> str:
        kind_name = rec.kind_name
        rel_dir = self.config.dir_for_kind(kind_name)
        return os.path.join(rel_dir, record_mod.filename_for(kind_name, rec.number, rec.title))

    def write(self, rec: Record, relpath: str | None = None, overwrite: bool = False) -> str:
        """The one place a record reaches disk. Rendered, then read back first.

        `render_checked` raises before anything is created -- no directory, no
        file, no number -- if this module's own parser would not read the record
        back as what was meant. Every writer goes through here: `reg new` is the
        only caller, and nothing else in the tool opens a record for writing.

        The number needs no separate transaction. `next_number` is DERIVED by
        scanning the records on disk rather than stored in a counter file, so a
        write that refuses leaves the count exactly where it was; the next run
        allocates the same number. Allocating after the round-trip instead would
        buy nothing and cost the check its subject -- `id` is a field, so it has
        to exist before there is anything to validate.

        The default is write-ONCE. A new record has by definition no file yet,
        so an existing path means the allocation was wrong -- and a record is
        hand-written prose, so truncating one destroys the only copy of an
        argument nothing else holds. `overwrite=True` is the explicit path for a
        caller that MEANS to replace a record it has already read (a promotion, a
        migration); it has to be asked for, so it can never happen by accident.
        Both paths go through `atomic.atomic_write_text`, which turns the write
        into a rename over a fully written temp file: a record survives a failed
        rewrite whole, not half.
        """
        target = relpath or rec.path or self.path_for(rec)
        text = frontmatter.render_checked(rec.ordered_meta(), rec.body)
        full = os.path.join(self.root, target)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        try:
            atomic.atomic_write_text(full, text, overwrite=overwrite)
        except FileExistsError:
            raise StoreError(
                f"{target} already exists; refusing to overwrite a record. "
                "Its number is already taken -- run `reg lint` and fix what it "
                "reports before allocating another.")
        rec.path = target
        return target
