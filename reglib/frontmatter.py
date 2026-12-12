#!/usr/bin/env python3
"""frontmatter.py -- a deliberately small YAML *subset* parser for record headers.

Why a subset and not PyYAML
---------------------------
``reg`` runs under a Claude hook, under pre-commit and under cron, where the
interpreter is a bare ``python3``. PyYAML is *not* importable there on this
machine, and a tool that needs a pip install in every consuming project is not
adoptable. So the header format only has to *look* like YAML -- so editors
highlight it, agents write it untaught, and adrkit-shaped files import cleanly --
while being parsed by the ~200 lines below.

Why REFUSE rather than guess
----------------------------
A parser that guesses produces a record that silently means something other than
what it says, which is precisely the failure class this whole tool exists to
prevent. Every construct outside the subset is a hard error naming the line.
Where real YAML would read a line differently -- a bare ``[`` starting a flow
sequence, an unquoted ``#`` starting a comment, an unquoted ``: `` starting a
nested mapping -- this module refuses instead of diverging.

Which direction is actually guaranteed
--------------------------------------
The WRITE path is. Everything this module emits is *readable* by a real YAML
parser: ``_quote_if_needed`` quotes the indicators and the plain scalars a
YAML 1.1 resolver would refuse or retype -- **except for numbers and dates**,
which resolve to int/float/date and are left bare on purpose (see
``_YAML_COERCED`` below for the measurement, and ADR-0306 for the argument).
So the guarantee is that the file opens, not that every scalar comes back a
string. ``dump_checked`` then parses the rendered text back before it reaches
disk (ADR-0149, ADR-0306).

The READ path is NOT, and that asymmetry is deliberate rather than pending.
Records are plain Markdown and get hand-edited, and nothing here inspects what
a human hands it: a hand-written ``title: - a list-looking title`` is read as
the string ``- a list-looking title``, ``reg lint`` reports no findings, and
PyYAML 6.0.3 refuses the whole file (measured 2026-09-17). The refusals above
narrow that gap one hazard at a time; they do not close it. So read this
module's YAML-compatibility claim as covering what ``reg`` writes, never as a
property of every file it will accept.

The subset
----------
::

    ---
    # a full-line comment
    key: bare value
    key: "quoted value"
    key: ''
    listkey:
      - item
      - "quoted item"
    ---

Refused: nested mappings, flow collections (``[a, b]`` / ``{a: b}``), block
scalars (``|`` / ``>``), anchors, aliases, tags, merge keys, inline comments,
duplicate keys, tab indentation, and a document that does not open with ``---``.

Values are ALWAYS strings, or lists of strings. Nothing is coerced to int, bool,
float, null or date -- ``reg`` validates shape in the linter, where a bad value
can be reported with a rule name instead of silently becoming ``True``.
"""
from __future__ import annotations

import re

__all__ = [
    "FrontmatterError",
    "split",
    "parse",
    "parse_file",
    "parse_file_meta",
    "read_body",
    "dump",
    "dump_checked",
    "render",
    "render_checked",
]

DELIM = "---"

# A key is lowercase snake_case. Deliberately narrow: it keeps the rendered form
# stable and makes a typo'd key a refusal rather than a silently ignored field.
_KEY_RE = re.compile(r"^[a-z][a-z0-9_]*$")

# Leading characters that mean something in real YAML. An unquoted value may not
# start with one of these, because a real parser would not read it as a string.
_YAML_SIGILS = "[]{}&*!|>%@`,"
#: Bare `-`, `?` and `:` are YAML indicators, not scalars. Emitted bare they
#: make a real parser refuse the whole document; this parser reads them back
#: as strings, so `dump_checked` never noticed.
_YAML_BARE_INDICATORS = frozenset(("-", "?", ":", "="))
#: An indicator followed by a space OPENS something -- a sequence entry, a
#: complex key, a value. `": "` is already covered by the `": " in value`
#: clause below; the other two were not, and `- x` is the one that was measured
#: breaking PyYAML 6.0.3 on 2026-09-17.
_YAML_INDICATOR_SPACE = frozenset(("- ", "? "))
#: Plain scalars a YAML 1.1 resolver turns into None or a bool. These parse --
#: the file opens -- and come back as the wrong TYPE, which is the worse half:
#: a refusal is loud and a retype is not. Matched case-insensitively, because
#: the resolver accepts `Null`, `NULL`, `True`, `Off` and the rest.
#:
#: Numbers and dates resolve too and are deliberately absent, and the exclusion
#: is FIELD-BLIND: `created: 2026-09-17` read as a date by an external consumer
#: is CORRECT, but so is a *title* of `123` coming back as int 123, or `1:30` as
#: int 90 -- that is the accepted cost, not a claim it cannot bite. Quoting
#: numbers would rewrite the created line of every live record to buy nothing.
#: The churn measurement behind that is 284 records, 0 rendered differently --
#: the registry as it stood BEFORE ADR-0306 was added, so `reg lint` counting
#: 285 is not a fourth number. ADR-0306 and the suite carry the same 284.
_YAML_COERCED = frozenset(
    ("~", "null", "true", "false", "yes", "no", "on", "off"))


class FrontmatterError(ValueError):
    """Raised for anything outside the accepted subset. Always names a line."""

    def __init__(self, message: str, line_no: int | None = None) -> None:
        self.line_no = line_no
        if line_no is not None:
            message = f"line {line_no}: {message}"
        super().__init__(message)


def _lines(text: str) -> list[str]:
    """`text` split at line endings only: `\r\n`, `\r` and `\n`.

    `str.splitlines` also splits at form feed, vertical tab, the file, group
    and record separators, NEL, U+2028 and U+2029, and the join that rebuilds
    a body writes each back as a newline: a `reg set --owner` turned a form
    feed in a body into a line break. Like `splitlines`, a final line ending
    opens no empty last line.
    """
    lines = re.split(r"\r\n|\r|\n", text)
    if lines[-1] == "":
        lines.pop()
    return lines


def split(text: str) -> tuple[str, str]:
    """Split a record file into (frontmatter_text, body).

    The document MUST open with a ``---`` line -- a record without a header is
    not a record, and treating one as an empty-header record would let a
    malformed file pass the linter as a well-formed one with no fields.
    """
    lines = _lines(text)
    if not lines or lines[0].strip() != DELIM:
        raise FrontmatterError(f"file must start with a {DELIM!r} line", 1)
    for idx in range(1, len(lines)):
        if lines[idx].strip() == DELIM:
            return "\n".join(lines[1:idx]), "\n".join(lines[idx + 1:]).lstrip("\n")
    raise FrontmatterError(f"unterminated frontmatter: no closing {DELIM!r}", len(lines))


def _unquote(raw: str, line_no: int) -> str:
    """Resolve one scalar. Quoted forms are unescaped; bare forms are validated."""
    if len(raw) >= 2 and raw[0] == raw[-1] and raw[0] in "\"'":
        inner = raw[1:-1]
        if raw[0] == "'":
            if "'" in inner:
                raise FrontmatterError(
                    "single-quoted value may not contain a quote; use double quotes",
                    line_no,
                )
            return inner
        # Double-quoted: support the two escapes a record realistically needs.
        # An unknown escape is refused rather than passed through, so \\n does not
        # silently mean two different things here and in a real YAML parser.
        out, i = [], 0
        while i < len(inner):
            ch = inner[i]
            if ch == "\\":
                if i + 1 >= len(inner):
                    raise FrontmatterError("value ends with a dangling backslash", line_no)
                nxt = inner[i + 1]
                if nxt not in '"\\':
                    raise FrontmatterError(
                        rf"unsupported escape '\{nxt}'; only \" and \\ are accepted",
                        line_no,
                    )
                out.append(nxt)
                i += 2
                continue
            if ch == '"':
                raise FrontmatterError("unescaped quote inside a double-quoted value", line_no)
            out.append(ch)
            i += 1
        return "".join(out)

    if raw.startswith(("\"", "'")) or raw.endswith(("\"", "'")):
        raise FrontmatterError("unbalanced quotes", line_no)
    if raw == "":
        raise FrontmatterError(
            "empty value; write '' explicitly so an omission cannot look like a typo",
            line_no,
        )
    if raw[0] in _YAML_SIGILS:
        raise FrontmatterError(
            f"value starts with {raw[0]!r}, which is YAML syntax; quote it", line_no
        )
    if ": " in raw or raw.endswith(":"):
        raise FrontmatterError("bare value contains ': '; quote it", line_no)
    # The other half of the comment rule. `' #'` caught a hash with something
    # before it and missed the one that starts the value: real YAML reads
    # `key: #note` as an EMPTY value with a trailing comment, this module read
    # it as the string `#note`, and the two answers differ silently. Refused
    # here and quoted on dump, so this ONE hazard is handled symmetrically.
    # That is per-hazard, not a general contract: see the module docstring --
    # the write path is guaranteed YAML-readable, the read path is only ever as
    # strict as the hazards this function happens to list.
    if raw[0] == "#":
        raise FrontmatterError("bare value starts with '#'; quote it", line_no)
    if " #" in raw:
        raise FrontmatterError("bare value contains ' #', which YAML reads as a comment; quote it", line_no)
    return raw


def parse(text: str, first_line: int = 2) -> dict[str, object]:
    """Parse frontmatter text (without the ``---`` fences) to a dict.

    ``first_line`` is the line number this text's FIRST line has in the file it
    came from, and it exists so an error can name a line the reader can go to.
    The default of 2 suits a record, where line 1 is the opening ``---``;
    ``.reg/config`` is a bare header with no fences, so it passes 1. Reporting a
    config error one line low sends the reader to the line ABOVE the fault --
    which, in a file that is mostly commented-out examples, is a comment.
    """
    data: dict[str, object] = {}
    current_list: list[str] | None = None
    current_key: str | None = None

    for offset, line in enumerate(_lines(text)):
        line_no = offset + first_line
        if "\t" in line:
            raise FrontmatterError("tab in frontmatter; use spaces", line_no)
        stripped = line.strip()
        if not stripped:
            continue
        if stripped.startswith("#"):
            continue

        if stripped.startswith("- "):
            if current_list is None:
                raise FrontmatterError("list item outside any list key", line_no)
            current_list.append(_unquote(stripped[2:].strip(), line_no))
            continue
        if stripped == "-":
            raise FrontmatterError("empty list item", line_no)

        if line[:1].isspace():
            raise FrontmatterError("unexpected indentation; nested mappings are not supported", line_no)

        # A key that opened a list and received no items before the next key
        # would otherwise become a silent empty list -- "refuse rather than
        # guess" applies here too, and only the end-of-input case was covered.
        if current_key is not None and not data[current_key]:
            raise FrontmatterError(
                f"key {current_key!r} opens a list but has no items; "
                "write the value inline or remove the key", line_no)

        key, sep, rest = line.partition(":")
        if not sep:
            raise FrontmatterError("line is neither 'key: value' nor '- item'", line_no)
        key = key.strip()
        if not _KEY_RE.match(key):
            raise FrontmatterError(f"invalid key {key!r}; expected lower_snake_case", line_no)
        if key in data:
            raise FrontmatterError(f"duplicate key {key!r}", line_no)

        rest = rest.strip()
        if rest == "":
            current_list = []
            current_key = key
            data[key] = current_list
        else:
            data[key] = _unquote(rest, line_no)
            current_list = None
            current_key = None

    if current_key is not None and not data[current_key]:
        raise FrontmatterError(
            f"key {current_key!r} opens a list but has no items; "
            "write the value inline or remove the key"
        )
    return data


def parse_file(path, fenced: bool = True) -> tuple[dict[str, object], str]:
    """Read a header file and return (metadata, body).

    ``fenced=True`` is a RECORD (or a tool ``meta``): the ``---`` fences are
    required, and their absence is the error `split` raises. ``fenced=False`` is
    ``.reg/config``, which is a bare header with no fences and no body -- read
    through the fenced path its every reported line number was one too high.

    A fenced document still reads unfenced, so a config pasted out of a record
    works; the tolerance lives here rather than in the caller, so the line
    numbering and the fence handling cannot drift apart.
    """
    with open(path, "r", encoding="utf-8") as fh:
        text = fh.read()
    if fenced or text.lstrip().startswith(DELIM):
        meta_text, body = split(text)
        return parse(meta_text), body
    return parse(text, first_line=1), ""


def parse_file_meta(path) -> dict[str, object]:
    """A RECORD's metadata, WITHOUT reading past the closing fence.

    Same answer as ``parse_file(path)[0]``, same errors on the same line
    numbers -- it stops at the ``---`` that ends the header instead of reading
    and re-joining a body nobody asked for. ``Store.load`` runs on every hook
    invocation and wants only this half; the body comes back through
    ``read_body`` on the rare access that needs it (see ``record.DeferredBody``).

    No ``fenced`` switch, unlike ``parse_file``. A record's fences are required,
    and the unfenced reading exists for exactly one file -- ``.reg/config``,
    which is a header with no body and nothing to stop early for, so it keeps
    reading through ``parse_file(..., fenced=False)``. A parameter with no
    caller is a branch no test covers.

    ``parse_file`` is deliberately left alone rather than reimplemented on top
    of this. Its contract -- one read, ``(meta, body)`` -- is what every other
    caller holds, and a "cheap" version that returns a different shape is how
    two readers of the same file come to disagree about what is in it.
    """
    with open(path, "r", encoding="utf-8") as fh:
        if fh.readline().strip() != DELIM:
            raise FrontmatterError(f"file must start with a {DELIM!r} line", 1)
        header: list[str] = []
        for line in fh:
            if line.strip() == DELIM:
                return parse("".join(header))
            header.append(line)
    # The line `split` names for this: the last one in the file, which is where
    # a reader has to add the fence that is missing.
    raise FrontmatterError(
        f"unterminated frontmatter: no closing {DELIM!r}", len(header) + 1)


def read_body(path) -> str:
    """A RECORD's body, without parsing its frontmatter.

    The other half of ``parse_file_meta``, and fenced for the same reason. The
    fences are still located -- the body is defined as what follows them -- but
    no scalar is unquoted, which is where the parse cost actually is.
    """
    with open(path, "r", encoding="utf-8") as fh:
        return split(fh.read())[1]


def _quote_if_needed(value: str) -> str:
    """Emit a scalar in the narrowest form this parser will read back.

    This list is not the guarantee -- `dump_checked` is (ADR-0149). It is the
    ENCODER, and a hazard missing from it turns a value the subset can carry
    into a refused write. Two were: a value ENDING in a quote (`say "hi"`) was
    emitted bare and read back as `unbalanced quotes`, and a value STARTING with
    `#` was emitted bare, which real YAML reads as an empty value plus a
    comment. Both are symmetric with `_unquote` above; keep them that way.

    The three clauses added on 2026-09-17 are a different KIND of hazard from
    the rest of this list, and that is why they are here rather than left to
    `dump_checked`. Every other entry protects THIS parser from text it would
    not read back. These protect a parser this module cannot run: reg is
    stdlib-only, so conformance is pinned in tests/test_reg_records_fields.sh against
    renderings measured with PyYAML 6.0.3, not asserted at write time.
    """
    if value == "":
        return "''"
    needs = (
        value[0] in _YAML_SIGILS
        or value in _YAML_BARE_INDICATORS
        or value[:2] in _YAML_INDICATOR_SPACE
        or value.lower() in _YAML_COERCED
        or value != value.strip()
        or ": " in value
        or value.endswith(":")
        or " #" in value
        or value[0] == "#"
        or value[0] in "\"'"
        or value[-1] in "\"'"
    )
    if not needs:
        return value
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def _dump_entries(data: dict[str, object]) -> list[tuple[str, list[str]]]:
    """One (key, lines) pair per field, in order. The unit `dump` joins."""
    out: list[tuple[str, list[str]]] = []
    for key, value in data.items():
        if not _KEY_RE.match(key):
            raise FrontmatterError(f"invalid key {key!r}")
        if isinstance(value, (list, tuple)):
            lines = [f"{key}:"] + [f"  - {_quote_if_needed(str(item))}" for item in value]
        else:
            lines = [f"{key}: {_quote_if_needed(str(value))}"]
        out.append((key, lines))
    return out


def dump(data: dict[str, object]) -> str:
    """Render a dict back to frontmatter text, in the canonical form."""
    out: list[str] = []
    for _key, lines in _dump_entries(data):
        out.extend(lines)
    return "\n".join(out)


def render(data: dict[str, object], body: str) -> str:
    """Render a complete record file: fenced frontmatter plus body."""
    body = body.strip("\n")
    return f"{DELIM}\n{dump(data)}\n{DELIM}\n\n{body}\n"


# ---------------------------------------------------------------------------
# The round-trip gate
# ---------------------------------------------------------------------------

def _normalise(value: object) -> object:
    """The shape `parse` would hand back for a value `dump` was given."""
    if isinstance(value, (list, tuple)):
        return [str(item) for item in value]
    return str(value)


def _blame(data: dict[str, object], line_no: int | None) -> str | None:
    """Map a parse error's line number in a rendered document back to its key.

    Line 1 is the opening fence, so the first field's first line is line 2.
    A field whose VALUE contains a newline occupies more physical lines than it
    has entries, which is one of the shapes this gate exists to catch, so the
    count is taken over the rendered text rather than over the entries.
    """
    if line_no is None:
        return None
    cur = 2
    for key, lines in _dump_entries(data):
        span = len("\n".join(lines).splitlines()) or 1
        if cur <= line_no < cur + span:
            return key
        cur += span
    return None


def dump_checked(data: dict[str, object]) -> str:
    """`dump`, but refuse to return text this module would not read back.

    THE PROPERTY, ASSERTED ONCE OVER THE FINISHED ARTIFACT. `_quote_if_needed`
    decides quoting from a list of hazards, and any such list is a claim that
    the author thought of every spelling -- which is exactly the claim that was
    false: a value ENDING in a quote was emitted bare, `_unquote` then refused
    it as `unbalanced quotes`, and the record dropped out of the store. A value
    containing a newline is the same bug with a different spelling. Rather than
    add a clause per hazard and wait for the next one, parse the rendered text
    back and compare: that catches every current and future spelling, including
    ones nobody has thought of.

    It has to fail CLOSED, and it does -- an unreadable render raises rather
    than returning text -- because the damage is not the bad file. A record that
    does not parse does not load, `Store.next_number` counts loaded records, and
    the next `reg new` hands out the SAME number: two files claiming `ADR-0001`,
    which breaks the one invariant every `@reg` marker rests on. `reg lint`
    cannot even report the collision, because the broken half is not in the
    store to be compared against.
    """
    text = dump(data)
    try:
        parsed = parse(text)
    except FrontmatterError as exc:
        key = _blame(data, exc.line_no)
        where = f"field {key!r}" if key else "the header"
        detail = f" (value: {data[key]!r})" if key is not None and key in data else ""
        raise FrontmatterError(
            f"refusing to write: {where} does not survive this parser -- "
            f"{exc}{detail}"
        ) from exc
    for key, value in data.items():
        want = _normalise(value)
        if key not in parsed:
            raise FrontmatterError(
                f"refusing to write: field {key!r} was dropped by the parser "
                f"that has to read it back (value: {value!r})")
        if parsed[key] != want:
            raise FrontmatterError(
                f"refusing to write: field {key!r} does not survive this parser "
                f"-- wrote {want!r}, read back {parsed[key]!r}")
    extra = [k for k in parsed if k not in data]
    if extra:
        raise FrontmatterError(
            "refusing to write: the rendered header parses back with fields "
            f"nobody asked for: {', '.join(sorted(extra))}")
    for key, value in data.items():
        for item in (value if isinstance(value, (list, tuple)) else [value]):
            bad = _unwritable(str(item))
            if bad:
                raise FrontmatterError(
                    f"refusing to write: field {key!r} holds {bad} (value: {item!r})")
    return text


def _unwritable(text: str) -> str | None:
    """What in `text` a record file cannot hold, or None.

    This parser reads control characters back unchanged, so the round trip
    passes them; a real YAML parser refuses the whole header (ADR-0306), and a
    title pasted with a terminal's colour codes is the way one arrives. A lone
    surrogate is an argument byte that was not UTF-8, which the write would
    otherwise fail on with a traceback. Tab, CR and LF are left to the round
    trip, which already refuses them with its own message.
    """
    for ch in text:
        o = ord(ch)
        if 0xD800 <= o <= 0xDFFF:
            return "bytes that are not UTF-8"
        if ch not in "\t\r\n" and (o < 0x20 or 0x7F <= o <= 0x9F or o in (0x2028, 0x2029)):
            return f"the control character U+{o:04X}"
    return None


def render_checked(data: dict[str, object], body: str) -> str:
    """`render`, gated by `dump_checked`. The only renderer that reaches disk.

    The body needs no check of its own: `split` requires an opening fence and
    the first closing one, both of which `render` writes itself, so whether a
    document parses is decided entirely by the header. Checking the body's exact
    bytes instead of its meaning would refuse records over line endings, which
    is a cost with no failure behind it.
    """
    header = dump_checked(data)
    if any("\ud800" <= ch <= "\udfff" for ch in body):
        raise FrontmatterError("refusing to write: the body holds bytes that are not UTF-8")
    body = body.strip("\n")
    return f"{DELIM}\n{header}\n{DELIM}\n\n{body}\n"
