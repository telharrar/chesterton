#!/usr/bin/env python3
"""record.py -- the record model: kinds, dispositions, and what each one requires.

One record is one fact, in one file, with one disposition. That is the whole
schema, and it is the structural answer to the failure this tool was built for:
a record whose body buried an unfixed item inside an entry marked FIXED, so that
nothing could find the open half and it was re-discovered from scratch fifteen
days later at full cost.

Two rules carry most of the weight:

* ``disposition`` is REQUIRED and has NO DEFAULT. A register with a disposition
  column drives elimination; one with only a severity/containment column drives
  accumulation. Both experiments were run in one repository and both results were
  observed, so the incentive lives in the schema rather than in exhortation.

* The cost sits on KEEPING a degradation, never on DISCLOSING one. ``eliminated``
  is the cheapest path -- open and close in one commit, no extra fields.
  ``accepted`` is the expensive one: it demands a reason AND a falsifier. Raising
  the price of *recording* would buy under-reporting, and a register believed
  complete but silently isn't is worse than the status quo.

The identity rule
-----------------
The NUMBER is the identity; the prefix is a rendered affordance of ``kind``. The
counter is repo-wide across every record directory, so ``FLBK-0008`` existing
means nothing else is 0008 -- which is what makes a bare ``@reg 0008`` marker
unambiguous and a re-kind cheap (rename the file, the number never moves).
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field


__all__ = [
    "Disposition", "Kind", "KINDS", "PREFIXES", "Record", "DeferredBody",
    "BodyUnreadable",
    "kind_for_prefix", "parse_id", "format_id", "slugify", "filename_for",
    "FIELD_ORDER", "OPEN_STATES",
    "SETTABLE_FIELDS", "ChangeRefused", "apply_changes", "supersede",
    "PLACEHOLDERS", "placeholder_line", "stale_placeholder", "drop_placeholder",
    "ID_PREFIX", "ID_NUMBER", "ID_BODY", "FILENAME_ID_RE",
]


@dataclass(frozen=True)
class Disposition:
    """One allowed value of ``disposition`` for one kind."""
    name: str
    state: str                      # "open" = still needs a human decision
    requires: tuple[str, ...] = ()  # extra fields this disposition demands
    live_risk: bool = False         # decided, but the degradation is still there
    blurb: str = ""


@dataclass(frozen=True)
class Kind:
    name: str
    prefix: str
    dispositions: tuple[Disposition, ...]
    extra_required: tuple[str, ...] = ()
    blurb: str = ""
    #: What `reg new` scaffolds as the body when none is given. Per kind, because
    #: the question worth answering differs: one prompt for every kind asked an
    #: ADR "what it hides" and a constant for its "blast radius" (TODO-0442).
    body_prompt: str = ""

    def disposition(self, name: str) -> Disposition | None:
        for d in self.dispositions:
            if d.name == name:
                return d
        return None

    @property
    def disposition_names(self) -> tuple[str, ...]:
        return tuple(d.name for d in self.dispositions)


# "What would reopen this?" is demanded wherever a record is being closed or
# deliberately kept, and nowhere else. A closure without a falsifier is how a
# finding comes back wearing different clothes.
_RISK_DISPOSITIONS = (
    Disposition("eliminated", "closed", (),
                blurb="removed; the code now fails loudly instead"),
    Disposition("guarded", "closed", (),
                blurb="still there, but something detects and reports it"),
    Disposition("accepted", "closed", ("reason", "reopen_when"), live_risk=True,
                blurb="deliberately kept; needs a reason and a falsifier"),
    Disposition("unreviewed", "open", (),
                blurb="recorded but nobody has judged it -- honest import state"),
    # "Looked at, decision pending" is a genuinely different state from "nobody
    # looked", and collapsing them loses the thing that matters: whether the
    # next person needs to redo the investigation or only make the call.
    # Without it, a record with a full evidence trail still reads `unreviewed`,
    # which is a lie that costs the investigation twice.
    Disposition("in-progress", "open", (),
                blurb="investigated; the evidence is in the body, the decision is not made"),
)

_TASK_DISPOSITIONS = (
    Disposition("open", "open", (), blurb="known-incomplete, nobody on it"),
    Disposition("in-progress", "open", (), blurb="actively being worked"),
    Disposition("done", "closed", ("reopen_when",),
                blurb="resolved; must say what would reopen it"),
    Disposition("wontfix", "closed", ("reason",),
                blurb="permanently accepted, with a reason"),
)

_ADR_DISPOSITIONS = (
    Disposition("proposed", "open", (), blurb="drafted, not agreed"),
    Disposition("accepted", "closed", (), blurb="in force"),
    Disposition("superseded", "closed", ("superseded_by",),
                blurb="replaced; removable with reg retire"),
)

KINDS: dict[str, Kind] = {
    k.name: k for k in (
        Kind("fallback", "FLBK", _RISK_DISPOSITIONS,
             blurb="a site that degrades SILENTLY -- turns 'we do not know' into an answer",
             body_prompt="TODO: what it turns 'unknown' into, the blast radius, what was done."),
        Kind("assumption", "ASMP", _RISK_DISPOSITIONS,
             blurb="a belief the code relies on that could be false",
             body_prompt="TODO: what relies on it, what breaks if it is false, how you would notice."),
        Kind("constant", "CONS", _RISK_DISPOSITIONS, extra_required=("value",),
             blurb="a magic value and what it means",
             body_prompt="TODO: where the value comes from, what depends on it, what would change it."),
        Kind("deferred", "TODO", _TASK_DISPOSITIONS,
             blurb="known-incomplete work",
             body_prompt="TODO: what is missing, what it blocks, what closing it takes."),
        Kind("decision", "ADR", _ADR_DISPOSITIONS,
             blurb="a choice among real alternatives, hard to reverse",
             body_prompt="TODO: the alternatives, why this one, what it costs."),
    )
}

PREFIXES: dict[str, str] = {k.prefix: k.name for k in KINDS.values()}

OPEN_STATES = ("open",)

# Every field a record may carry, in the order they are rendered. A stable order
# keeps diffs small and makes a hand-edited record converge on canonical form.
#
# `severity` was here and is deliberately gone: nothing wrote it, nothing
# validated it, nothing rendered a value for it and no document described it. A
# column in the schema with no writer is a promise the tool does not keep -- and
# this one promised the exact axis the disposition column exists to replace (see
# the module docstring: a severity column drives accumulation). Reinstating it
# means giving it a writer and a validator first.
FIELD_ORDER = (
    "id", "kind", "title", "disposition",
    # What the work is, from the repository's own `areas:` list (ADR-0594).
    # Whether a name is on that list needs the config, so lint and the commands
    # check it, not `validate()`.
    "area", "value",
    "reason", "reopen_when", "check", "superseded_by", "supersedes", "owner", "since",
    "affects", "symbols",
    "pattern", "pattern_gloss", "created",
    # The date a command last changed the record (TODO-0431). Written by
    # `reg set` and `reg supersede`, never by hand and never backfilled: an
    # absent `updated` means no command has changed it, not that nothing did.
    "updated",
    # Provenance, written only by `reg import` and only until a human has
    # triaged the record. `imported` is the SWITCH -- while it is present the
    # linter folds "no anchor" and "no falsifier" into one `import-incomplete`
    # warning, and removing it is what re-arms both errors -- so it is a date
    # rather than a boolean: "when did this arrive" is the question a stale
    # untriaged record has to answer. `legacy_id` and `legacy_status` are the
    # two facts an import can otherwise destroy: the number every other
    # repository's citations already use, and a status word this schema has no
    # disposition for (`rejected`, `deprecated`).
    "imported", "legacy_id", "legacy_status",
)

COMMON_REQUIRED = ("id", "kind", "title", "disposition", "affects", "created")

# The id grammar, in ONE place. Four modules matched ids and each carried its
# own copy of `[A-Z]{3,4}` and `\d{...}`: `_ID_RE` here, the filename recogniser
# in store.py, the prose-citation regex in lint.py and the `@reg` marker regex
# in anchors.py. Widening the prefix to five letters would have had to be
# remembered in all four, and the one that was forgotten would fail SILENTLY --
# a marker that stops being scanned reports nothing, it just stops being found.
ID_PREFIX = r"[A-Z]{3,4}"
ID_NUMBER = r"\d{1,6}"
#: A full id as it is written on a filename or in prose: ``FLBK-0008``.
ID_BODY = ID_PREFIX + "-" + ID_NUMBER

_ID_RE = re.compile(r"^(?:(?P<prefix>%s)-)?(?P<num>%s)$" % (ID_PREFIX, ID_NUMBER))
_DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")

# Leading "PREFIX-NNNN" of a record filename. Two callers: store.py reads it as
# the recovery path when the id field itself is unreadable, lint.py to compare
# the name against the id field. Neither may split on "-" -- a one-dash name (`FLBK-0009.md`) has
# no second dash to split on, so the check that read `base.split("-")[1]` simply
# skipped it and a renamed record kept its old number unchallenged.
FILENAME_ID_RE = re.compile(r"^(%s)" % ID_BODY)


def kind_for_prefix(prefix: str) -> Kind | None:
    name = PREFIXES.get(prefix.upper())
    return KINDS.get(name) if name else None


def parse_id(text: str) -> tuple[str | None, int] | None:
    """Parse ``FLBK-0008`` or a bare ``0008``. Returns (prefix|None, number).

    A bare number is legal precisely because the counter is repo-wide: there is
    exactly one 0008, so ``@reg 0008`` cannot be ambiguous, and a marker written
    that way survives a re-kind untouched.
    """
    m = _ID_RE.match(text.strip())
    if not m:
        return None
    return m.group("prefix"), int(m.group("num"))


#: The number half of an id as it is MINTED, and therefore as it is CITED.
#: ``format_id`` below pads to four digits, so every id this registry has ever
#: written carries four of them, or five and six once the counter passes 9999.
#:
#: Deliberately NARROWER than ``ID_NUMBER`` above, and the two are not
#: interchangeable. ``ID_NUMBER`` describes what a *human types* -- ``reg show
#: 12``, ``@reg 12`` -- where a bare short number is shorthand that resolves by
#: number (ADR-0226), and it must stay permissive for that. Prose is the other
#: direction: nothing ever minted ``ADR-00``, so reading one as a citation is a
#: false positive on an ERROR-severity rule. That is not hypothetical -- a
#: record discussing the token ``ADR-00nn`` had ``ADR-00`` matched out of the
#: middle of it and was reported as citing a record numbered 00.
#:
#: Two mechanisms, and they answer different halves. The WIDTH above protects
#: PROSE -- a title or a body that discusses ``ADR-00nn`` is still scanned, and
#: still must not be read as a citation. ``check`` is protected by EXCLUSION
#: instead (lint.py drops that one key from the text it scans), because a check
#: is code: ``grep -c ADR-0999 f`` holds an id that is a literal to match, never
#: a pointer to follow, and no width rule can tell those apart. ``reopen_when``
#: is prose again as of 2026-09-14 and is scanned like any other field.
MINTED_ID_NUMBER = r"\d{4,6}"


def format_id(kind_name: str, number: int) -> str:
    kind = KINDS[kind_name]
    return f"{kind.prefix}-{number:04d}"


def _is_blank(value) -> bool:
    """True when a required field is PRESENT but says nothing.

    The check this replaced was ``value in ("", [], None)``, which is not
    whitespace-aware -- so a required field written as ``'   '`` satisfied the
    requirement while every consumer that asked ``if rec.<field>`` still saw
    nothing. A field that passes the requirement check and then reads as absent
    everywhere else is the worst of both: the record looks complete and behaves
    empty.

    Non-string scalars are deliberately never blank -- ``value: 0`` on a
    constant record is a real value, and stringifying it before the strip keeps
    that true.
    """
    if value is None:
        return True
    if isinstance(value, (list, tuple)):
        return not [x for x in value if str(x).strip()]
    return not str(value).strip()


def slugify(title: str, max_len: int = 48) -> str:
    s = re.sub(r"[^a-z0-9]+", "-", title.lower()).strip("-")
    if len(s) > max_len:
        s = s[:max_len].rstrip("-")
    return s or "untitled"


def filename_for(kind_name: str, number: int, title: str) -> str:
    return f"{format_id(kind_name, number)}-{slugify(title)}.md"


class BodyUnreadable(Exception):
    """A deferred body that could not be read when it was finally asked for.

    Carries its path, exactly like ``store.LoadError``, and is worded the same
    way -- because it reports the SAME fault, only later. ``Store.load`` used to
    read the whole record, so an undecodable byte anywhere in it became a
    ``LoadError`` at load time; ``parse_file_meta`` stops at the closing fence,
    so a fault in the BODY is not seen until something touches it.

    That gap is real rather than theoretical, and its edge moves: reading the
    header line by line pulls whole buffers, so a bad byte a few hundred bytes
    in still raises at load while the same byte at 20 KB does not. Nothing about
    a record should depend on where a `TextIOWrapper` chunk happens to end, so
    the deferred reader converts both cases into THIS, and the one caller that
    reads every body -- ``lint``, the blocking gate -- turns it into a finding
    and carries on with the other records. Raised rather than swallowed: an
    empty body would lint clean, which is the silent answer this whole tool
    exists to refuse.

    It is deliberately NOT caught in ``Store.write``. A record whose prose
    cannot be read must not be rewritten from a body nobody could see.
    """

    def __init__(self, path: str, message: str) -> None:
        self.path = path
        self.message = message
        super().__init__(f"{path}: {message}")


class DeferredBody:
    """A record body that has not been read off disk yet.

    Pass one as ``Record(body=...)`` and the ``body`` property below calls
    ``read`` once, on first access, and keeps the string it returns. A caller
    that already HAS the text (``reg new``) passes the text and nothing is ever
    read.

    It exists because the two halves of a record are wanted by different
    commands. ``Store.load`` parses every record on the hot path -- the Claude
    hook runs it on every edit -- and retrieval (``reg query``, ``reg hook``)
    renders frontmatter fields only. The body is read by three callers:
    ``lint`` (its ``dangling-reference`` and ``unanchored-body-path`` rules),
    ``reg show``, and ``Store.write`` on a record that was loaded. Deferring
    costs lint one extra open per record, which it pays because it wants every
    body anyway, and saves retrieval the body of all ~230 of them.

    ``read`` must return the SAME string a full parse would have: ``Store.write``
    renders a loaded record back out and ADR-0149's round-trip is what stops a
    rewrite from quietly rewording a record.
    """

    __slots__ = ("read",)

    def __init__(self, read) -> None:
        self.read = read


@dataclass
class Record:
    meta: dict
    body: str
    path: str = ""
    number: int = 0
    prefix: str = ""
    #: ``"<size>-<mtime_ns>"`` of the file this was read from; "" when unknown.
    #: A cache key for the hook's dedup, never an identity: it changes when
    #: the file does, which is all "have you seen THIS text" needs.
    stamp: str = ""

    @property
    def id(self) -> str:
        return str(self.meta.get("id", ""))

    @property
    def kind_name(self) -> str:
        return str(self.meta.get("kind", ""))

    @property
    def kind(self) -> Kind | None:
        return KINDS.get(self.kind_name)

    @property
    def title(self) -> str:
        return str(self.meta.get("title", ""))

    @property
    def disposition(self) -> str:
        return str(self.meta.get("disposition", ""))

    @property
    def affects(self) -> list[str]:
        v = self.meta.get("affects", [])
        return [str(x) for x in v] if isinstance(v, list) else [str(v)]

    @property
    def symbols(self) -> list[str]:
        v = self.meta.get("symbols", [])
        return [str(x) for x in v] if isinstance(v, list) else [str(v)]

    @property
    def supersedes(self) -> list[str]:
        """The records this one replaces -- the back half of `superseded_by`."""
        v = self.meta.get("supersedes", [])
        return [str(x) for x in v] if isinstance(v, list) else [str(v)]

    @property
    def superseded_by(self) -> str:
        return str(self.meta.get("superseded_by", "") or "").strip()

    @property
    def is_open(self) -> bool:
        k = self.kind
        d = k.disposition(self.disposition) if k else None
        return d.state in OPEN_STATES if d else True

    @property
    def is_live_risk(self) -> bool:
        k = self.kind
        d = k.disposition(self.disposition) if k else None
        return bool(d and d.live_risk)

    def validate(self) -> list[tuple[str, str]]:
        """Return [(rule_id, message)]. Empty means the record is well-formed.

        Shape only -- anchors are resolved against the filesystem in anchors.py,
        because that needs a repo root and this must stay pure.
        """
        problems: list[tuple[str, str]] = []
        meta = self.meta

        kind = self.kind
        if not self.kind_name:
            problems.append(("missing-field", "missing required field 'kind'"))
        elif kind is None:
            problems.append(
                ("unknown-kind",
                 f"unknown kind {self.kind_name!r}; expected one of {', '.join(sorted(KINDS))}")
            )

        for f_name in COMMON_REQUIRED:
            if f_name == "kind":
                continue
            if f_name not in meta or _is_blank(meta[f_name]):
                problems.append(("missing-field", f"missing required field {f_name!r}"))

        if kind is not None:
            for f_name in kind.extra_required:
                if f_name not in meta or _is_blank(meta[f_name]):
                    problems.append((
                        "missing-field",
                        f"kind {kind.name!r} requires field {f_name!r}",
                    ))

            if not self.disposition:
                problems.append((
                    "missing-disposition",
                    "disposition is required and has no default; one of "
                    + ", ".join(kind.disposition_names),
                ))
            else:
                disp = kind.disposition(self.disposition)
                if disp is None:
                    problems.append((
                        "unknown-disposition",
                        f"disposition {self.disposition!r} is not valid for kind "
                        f"{kind.name!r}; expected one of {', '.join(kind.disposition_names)}",
                    ))
                else:
                    for f_name in disp.requires:
                        if f_name not in meta or _is_blank(meta[f_name]):
                            problems.append((
                                "missing-falsifier" if f_name == "reopen_when" else "missing-field",
                                f"disposition {disp.name!r} requires {f_name!r} "
                                f"({disp.blurb})",
                            ))

        if not self.affects or all(not a.strip() for a in self.affects):
            problems.append((
                "no-anchor",
                "a record needs at least one 'affects' glob; without one nothing "
                "can surface it at the moment it matters",
            ))

        if "affects" in meta and not isinstance(meta["affects"], list):
            problems.append(("affects-not-list", "'affects' must be a list, even with one entry"))

        for f_name in ("created", "updated", "since"):
            value = str(meta.get(f_name, ""))
            if value and not _DATE_RE.match(value):
                problems.append(("bad-date", f"{f_name} {value!r} is not YYYY-MM-DD"))

        rid = self.id
        if rid:
            parsed = parse_id(rid)
            if parsed is None:
                problems.append(("bad-id", f"id {rid!r} is not PREFIX-NNNN"))
            else:
                prefix, _num = parsed
                if prefix is None:
                    problems.append(("bad-id", f"id {rid!r} must carry its kind prefix"))
                elif kind is not None and prefix != kind.prefix:
                    problems.append((
                        "prefix-mismatch",
                        f"id prefix {prefix!r} disagrees with kind {kind.name!r} "
                        f"(expected {kind.prefix!r}) -- auto-fixable, the number is the identity",
                    ))

        if "pattern_gloss" in meta and "pattern" not in meta:
            problems.append(("orphan-gloss", "'pattern_gloss' without a 'pattern'"))
        # PRESENT-but-empty is the case this rule spent its life not catching:
        # `reg new --pattern P` wrote `pattern_gloss: ""` unconditionally, so
        # the key existed, the check passed, and the record shipped with the one
        # line that is supposed to make it stand alone left blank. Tested with
        # `_is_blank` like every other required field -- the key's presence was
        # never the property worth checking.
        if "pattern" in meta and _is_blank(meta.get("pattern_gloss")):
            problems.append((
                "missing-gloss",
                "'pattern' needs a one-line 'pattern_gloss' so the record stands "
                "alone if the global pattern is later rewritten",
            ))

        return problems

    def ordered_meta(self) -> dict:
        """Metadata in canonical field order; unknown keys keep their order at the end."""
        out: dict = {}
        for key in FIELD_ORDER:
            if key in self.meta:
                out[key] = self.meta[key]
        for key, val in self.meta.items():
            if key not in out:
                out[key] = val
        return out


def _record_get_body(self) -> str:
    """`rec.body`, reading a deferred body once and caching the result."""
    value = self._body
    if isinstance(value, DeferredBody):
        value = value.read()
        self._body = value
    return value


def _record_set_body(self, value) -> None:
    self._body = value


# Assigned AFTER the decorator, and that is the whole trick: `@dataclass` reads
# the class body at decoration time, so a property written inside it would be
# taken as the field's default value and `body` would stop being a constructor
# argument. Assigning here leaves the generated `__init__(meta, body, path,
# ...)` exactly as it was -- it does `self.body = body`, which now lands on the
# setter -- so every caller keeps writing `Record(meta=..., body=...)` and every
# reader keeps writing `rec.body`. Only `Store.load` passes a `DeferredBody`.
Record.body = property(_record_get_body, _record_set_body,
                       doc="The record's prose. See DeferredBody.")


# ---------------------------------------------------------------------------
# changing an existing record (`reg set`, TODO-0429)
# ---------------------------------------------------------------------------

#: The prose and bookkeeping fields `reg set` may write. Everything else is
#: either identity (`id`, `kind`, `created`), a rename (`title` names the file,
#: which is `renumber`'s job), an anchor, which `reg set` changes one named
#: entry at a time and never writes whole (ADR-0522), or provenance only
#: `reg import` writes.
#: `superseded_by` is deliberately absent: a supersession is written on BOTH
#: records or on neither, which is `supersede`'s job (TODO-0430).
SETTABLE_FIELDS = ("area", "value", "reason", "reopen_when", "check", "owner", "since")

#: Every line `reg new` has written as the body of a record given no --body:
#: each kind's prompt, and the one an older reg scaffolded for every kind. The
#: line is reg's text, not the author's, so it goes once the body holds text of
#: its own (TODO-0509). A body that is ONLY the line keeps it: that is the
#: honest "nobody has written this yet".
PLACEHOLDERS = frozenset([k.body_prompt for k in KINDS.values()]
                         + ["TODO: what it hides, blast radius, what was done."])


def placeholder_line(body: str) -> str | None:
    """The placeholder line ``body`` opens with, or None."""
    first = body.strip("\n").partition("\n")[0].strip()
    return first if first in PLACEHOLDERS else None


def stale_placeholder(body: str) -> str | None:
    """The placeholder line ``body`` opens with, when text of its own follows it."""
    line = placeholder_line(body)
    return line if line and body.strip("\n").partition("\n")[2].strip() else None


def drop_placeholder(body: str) -> str:
    """``body`` without a leading placeholder line that has text after it."""
    if stale_placeholder(body) is None:
        return body
    return body.strip("\n").partition("\n")[2].lstrip("\n")


def _occurrences(text: str, sub: str) -> int:
    """How many times ``sub`` starts in ``text``, overlaps included."""
    count, at = 0, text.find(sub)
    while at != -1:
        count, at = count + 1, text.find(sub, at + 1)
    return count


class ChangeRefused(ValueError):
    """Every reason a requested change was refused, in one exception.

    All of them at once rather than the first: a close that is missing both
    its reason and its falsifier should say so in one run, not two.
    """

    def __init__(self, problems: list[str]):
        super().__init__("; ".join(problems))
        self.problems = problems


def apply_changes(rec: Record, *, disposition: str | None = None,
                  fields: dict | None = None, add_affects=(), drop_affects=(),
                  add_symbols=(), drop_symbols=(), unset=(),
                  keep=(), append_body: str | None = None, replace_body=(),
                  today: str | None = None) -> Record:
    """Return a NEW record with the changes applied; ``rec`` is not touched.

    Raises ChangeRefused for a change that is wrong on its face. Whether the
    result is a well-formed record is a separate question, answered by the
    caller with ``validate()`` -- the same rules `reg new` applies.

    ``replace_body`` is (old, new) pairs, applied in order, each to the body
    the one before left. A body is corrected, never rewritten whole
    (ADR-0522): ``old`` must occur exactly once, so the change is no larger
    than the text it names, and a correction may not leave the body blank.
    The match runs over the body alone, so no pair can reach the header.

    Anchors change one named entry at a time (ADR-0522): a drop must name an
    entry the record holds, an add one it does not, and drops apply before
    adds, so one call carries an anchor across a rename. Whether an added
    symbol resolves needs the tree, so that is the caller's check.

    The one rule that is NOT validate()'s: moving to a disposition that
    requires a field demands that field on THIS change. An open deferral's
    `reopen_when` describes how to close it ("Closed when ..."); carried into
    `done` it would pass validation and be the wrong falsifier, silently. So a
    value the record already holds counts only when ``keep`` names it -- a
    choice made where it can be seen, not inherited by default.

    ``since`` is the one date this function writes, and only when ``today`` is
    given: `in-progress` is the time-bounded state, so entering it stamps when,
    and leaving it removes a date that no longer describes anything. A
    ``since`` passed explicitly wins, and is refused outside `in-progress`.
    """
    fields = {k: v for k, v in (fields or {}).items() if v is not None}
    problems: list[str] = []
    kind = rec.kind
    if kind is None:
        raise ChangeRefused([f"{rec.id}: unknown kind {rec.kind_name!r}; fix the record by hand"])

    for name in fields:
        if name not in SETTABLE_FIELDS:
            problems.append(f"{name!r} cannot be set; settable: {', '.join(SETTABLE_FIELDS)}")
        elif _is_blank(fields[name]):
            problems.append(f"{name!r} was given empty; use --unset to remove a field")
    for name in unset:
        if name not in SETTABLE_FIELDS:
            problems.append(f"{name!r} cannot be unset; settable: {', '.join(SETTABLE_FIELDS)}")
        elif name not in rec.meta:
            problems.append(f"{name!r} is not set on {rec.id}, so it cannot be unset")
        elif name in fields:
            problems.append(f"{name!r} is both set and unset")

    changing = disposition is not None and disposition != rec.disposition
    target = kind.disposition(disposition) if disposition is not None else None
    if disposition == "superseded" and changing:
        problems.append(f"supersession is written on both records: use `reg supersede "
                        f"{rec.id} <NEW>` rather than a disposition change")
    elif disposition is not None and target is None:
        problems.append(f"disposition {disposition!r} is not valid for kind {kind.name!r}; "
                        f"expected one of {', '.join(kind.disposition_names)}")
    if keep and not changing:
        problems.append("--keep applies only to a disposition change")
    for name in keep:
        if name in fields:
            problems.append(f"{name!r} is both kept and given a new value")
        elif _is_blank(rec.meta.get(name)):
            problems.append(f"--keep {name}: {rec.id} has no {name!r} to keep")
    if changing and target is not None:
        for name in target.requires:
            if name in fields or name in keep:
                continue
            current = rec.meta.get(name)
            hint = (f"; it currently reads {str(current)!r} -- pass --keep {name} if that "
                    f"still holds" if not _is_blank(current) else "")
            problems.append(f"moving {rec.id} to {target.name!r} needs {name!r} on this "
                            f"command ({target.blurb}){hint}")

    result = disposition if disposition is not None else rec.disposition
    if "since" in fields and result != "in-progress":
        problems.append(f"'since' dates an in-progress record; {rec.id} would be {result!r}")

    affects = _change_anchors(rec, "affects", rec.affects, add_affects, drop_affects,
                              problems)
    symbols = _change_anchors(rec, "symbol", rec.symbols, add_symbols, drop_symbols,
                              problems)
    if append_body is not None and not append_body.strip():
        problems.append("--append-body was given no text")
    body = rec.body
    for old, new in replace_body:
        shown = old if len(old) <= 60 else old[:57] + "..."
        found = _occurrences(body, old) if old.strip() else 0
        if not old.strip():
            problems.append("--replace-body was given a blank OLD")
        elif found == 0:
            problems.append(f"--replace-body: {shown!r} is not in the body of {rec.id}")
        elif found > 1:
            problems.append(f"--replace-body: {shown!r} is in the body {found} times; "
                            f"give a longer OLD that occurs once")
        else:
            body = body.replace(old, new)
    if replace_body and rec.body.strip() and not body.strip():
        problems.append("--replace-body would leave the body blank; a body is corrected, "
                        "never rewritten whole")
    if problems:
        raise ChangeRefused(problems)

    meta = dict(rec.meta)
    if disposition is not None:
        meta["disposition"] = disposition
    meta.update(fields)
    for name in unset:
        del meta[name]
    if changing and today and "since" not in fields:
        if disposition == "in-progress":
            meta["since"] = today
        elif rec.disposition == "in-progress":
            meta.pop("since", None)
    if add_affects or drop_affects:
        meta["affects"] = affects
    if add_symbols or drop_symbols:
        if symbols:
            meta["symbols"] = symbols
        else:
            meta.pop("symbols", None)
    if append_body is not None:
        lead = body.rstrip("\n") + "\n\n" if body.strip() else ""
        body = lead + append_body.strip("\n") + "\n"
    body = drop_placeholder(body)
    return Record(meta=meta, body=body, path=rec.path, number=rec.number, prefix=rec.prefix)


def _change_anchors(rec: Record, noun: str, current: list[str], add, drop,
                    problems: list[str]) -> list[str]:
    """``current`` with ``drop`` removed and then ``add`` appended, each entry
    named exactly; what is wrong on its face goes to ``problems``."""
    flag = "affects" if noun == "affects" else "symbol"
    result = list(current)
    for entry in drop:
        if entry in add:
            problems.append(f"{entry!r} is both added and dropped")
        elif entry not in result:
            problems.append(f"--drop-{flag}: {entry!r} does not anchor {rec.id}")
        else:
            result.remove(entry)
    for entry in add:
        if not str(entry).strip():
            problems.append(f"--add-{flag} was given an empty {noun}")
        elif entry in drop:
            continue
        elif entry in result:
            problems.append(f"{entry!r} already anchors {rec.id}")
        else:
            result.append(str(entry))
    return result


def supersede(old: Record, new: Record, *, partial: bool = False) -> tuple[Record, Record]:
    """Return (old, new) with the supersession written on both; inputs untouched.

    ``old`` gets ``superseded_by: new``; ``new`` gets ``old`` in ``supersedes``.
    A full supersession of a decision also moves it to ``superseded``. A
    partial one -- or any non-decision, whose kind has no ``superseded`` --
    keeps its disposition, and ``superseded_by`` beside a disposition other than
    ``superseded`` is what "replaced in part" means.

    One side already written is accepted and completed, so this is also the
    repair for a supersession that was recorded on one record only. Whether the
    result closes a cycle needs the whole registry and is the caller's check.
    """
    problems: list[str] = []
    if old.id == new.id:
        problems.append(f"{old.id} cannot supersede itself")
    if new.kind_name != "decision":
        problems.append(f"{new.id} is a {new.kind_name or 'record of unknown kind'}; "
                        "only a decision can supersede")
    current = old.superseded_by
    if current and current != new.id:
        problems.append(f"{old.id} is already superseded by {current}")
    if current == new.id and old.id in new.supersedes and (
            partial or old.kind_name != "decision" or old.disposition == "superseded"):
        problems.append(f"{old.id} is already recorded as superseded by {new.id}")
    if problems:
        raise ChangeRefused(problems)

    old_meta = dict(old.meta)
    old_meta["superseded_by"] = new.id
    if not partial and old.kind_name == "decision":
        old_meta["disposition"] = "superseded"
    new_meta = dict(new.meta)
    if old.id not in new.supersedes:
        new_meta["supersedes"] = [s for s in new.supersedes if s.strip()] + [old.id]
    return (Record(meta=old_meta, body=old.body, path=old.path, number=old.number,
                   prefix=old.prefix),
            Record(meta=new_meta, body=new.body, path=new.path, number=new.number,
                   prefix=new.prefix))
