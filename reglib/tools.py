#!/usr/bin/env python3
"""tools.py -- the external tools a project invokes, and their captured help.

An agent writes a flag it remembers rather than a flag the installed binary
has; best case it errors, worst case it is accepted and means something else.
So the tools a project depends on are DECLARED (`.reg/tools`), their `--help`
is CAPTURED per version under `docs/help/`, and the flags in the tree are
checked against that capture. The declaration is a manifest rather than
records on purpose: "this repo uses curl" is inventory, not a fact to reason
about.

TAB-separated because a version command contains almost every other
delimiter. `note` is the final column and is joined to end of line, so it
alone may contain a tab. `help_cmd` names a fuller help where the default one
is knowingly partial, as `curl --help` is (ADR-0467). Column 2 says where the
tool lives (ADR-0496) and `version_cmd` may name where its version comes from
instead (ADR-0497).
"""
from __future__ import annotations

import datetime
import hashlib
import json
import os
import re
import shlex
import shutil
import socket
import subprocess
from dataclasses import dataclass

from . import anchors
from . import atomic
from . import langset as langset_mod
from . import shipped

__all__ = [
    "TOOLS_PATH", "EMPTY", "ToolSpec", "is_valid_name",
    "load_tools", "dump_tools", "add_tools", "is_valid_help_cmd",
    "is_valid_location", "is_valid_version_cmd", "location_label",
    "TOOLS_LOCAL_PATH", "is_valid_local_location", "load_local_locations",
    "local_location", "effective_location",
    "PROBE_TIMEOUT", "PROBE_TIMEOUT_PROBLEM",
    "find_binary", "resolve", "normalize_version", "probe_version",
    "HELP_ROOT", "CAPTURE_MAX_BYTES", "capture_dir", "captured_versions",
    "sub_filename", "capture", "META_NAME", "is_captured",
    "Invocation", "extract_invocations", "capture_flags", "newest_capture",
    "finished_captures",
    "toolsets_dir", "load_trivial", "discover",
]

# Owned by `anchors`, so modules needing only the path need not import this
# subsystem (ADR-0270); re-exported because callers spell it tools.TOOLS_PATH.
TOOLS_PATH = anchors.TOOLS_PATH

# A literal "-" is an EMPTY field, not the string "-": the columns are
# positional, so skipping one needs a placeholder.
EMPTY = "-"

_HEADER = ("# name\tlocation\tversion_cmd\tsubcommands\tversion_re\thelp_cmd"
           "\tnote\n")

# The columns `add_tools` may update on a declared tool. Anything else is
# ignored, so a typo'd field name cannot reach setattr (ADR-0458).
_UPDATABLE_FIELDS = ("location", "version_cmd", "subcommands", "version_re",
                     "help_cmd", "note")

# What may appear in the name column. Whitespace is refused because it is the
# tell of spaces typed where the format wants a tab (ADR-0457).
_VALID_NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.+-]*$")

# One word of a help spelling: an option or a bare command word (ADR-0459).
_HELP_CMD_WORD = re.compile(r"^-{0,2}[A-Za-z0-9][A-Za-z0-9=._-]*$")

# Column-2 values meaning PATH; the last three are the old `policy` column's,
# so a manifest from before ADR-0496 reads as it did and is never rewritten.
_PATH_LOCATIONS = ("any", "path", "pin", "unversioned")

# A conda environment or package name. No `/`, so never a path.
_CONDA_NAME = re.compile(r"^[A-Za-z0-9_][A-Za-z0-9_.+-]*$")

# A version_cmd beginning `<source>:` is not arguments to the tool (ADR-0497).
_VERSION_SOURCE = re.compile(r"^([a-z][a-z0-9-]*):")


def _probe_timeout(default: int = 5) -> tuple[int | float, str]:
    """Seconds a single version probe may take.

    Five bounds each call probe and capture make to a tool (the version probe,
    and each --help spelling capture tries), so a hung tool fails the command
    in seconds instead of stalling it.

    `REG_PROBE_TIMEOUT` overrides. Returns `(seconds, problem)`: a value that
    is not a positive number is ignored and the problem is RETURNED, never
    printed, because this runs at import and `reg hook` must stay silent.
    """
    raw = os.environ.get("REG_PROBE_TIMEOUT")
    if raw is None or not raw.strip():
        return default, ""
    try:
        value = float(raw)
    except ValueError:
        value = 0.0
    if value <= 0:
        return default, (f"ignoring REG_PROBE_TIMEOUT={raw!r}: not a positive "
                         f"number of seconds; using {default}")
    return value, ""


PROBE_TIMEOUT, PROBE_TIMEOUT_PROBLEM = _probe_timeout()

# The first run of two or more dotted numeric components, anywhere in the
# output. No position anchor, and no `\b` at either end: a leading boundary
# reads `v22.22.3` as `22.3` and a trailing one reads `1.9.15p5` as `1.9`
# (ASMP-0113).
_VERSION_RE = re.compile(r"(\d+\.\d+(?:\.\d+)*)")

# Where a capture lands: docs/help/<tool>/<version>/. Owned by `anchors`, like
# TOOLS_PATH.
HELP_ROOT = anchors.HELP_ROOT

# A cap, not a truncation: a larger capture is refused, because a silently
# short one looks complete (CONS-0109).
CAPTURE_MAX_BYTES = 512 * 1024

# Tried in order; the first spelling that produces output wins, and the one
# that ANSWERED is what the meta records. A spec's `help_cmd` replaces this
# list for the root help (see _help_spellings); subcommands always use it.
_HELP_ARGS = ("--help", "-h", "help")

# The sidecar's filename. Written LAST, it is the marker that a capture
# finished; the directory existing is not (ADR-0117).
META_NAME = "meta"


@dataclass
class ToolSpec:
    name: str
    location: str = "any"
    version_cmd: str = "--version"
    subcommands: tuple[str, ...] = ()
    version_re: str = ""
    help_cmd: str = ""
    note: str = ""

    @property
    def root_governs(self) -> bool:
        """`*` in the subcommands column -- see ROOT_GOVERNS."""
        return ROOT_GOVERNS in self.subcommands

    def row(self) -> str:
        subs = ",".join(self.subcommands) if self.subcommands else EMPTY
        # Separators are collapsed on write, so one spec is one line and one
        # column per field (FLBK-0121).
        cols = [
            _oneline(self.name),
            _oneline(self.location),
            _oneline(self.version_cmd) or EMPTY,
            _oneline(subs),
            _oneline(self.version_re) or EMPTY,
            _oneline(self.help_cmd) or EMPTY,
            _oneline(self.note, keep_tabs=True) or EMPTY,
        ]
        # Trailing empties are dropped, except version_cmd: there absent means
        # "use --version" and `-` means "this tool has no version command", so
        # trimming it would turn the second into the first. The other columns
        # read identically absent or `-`.
        while len(cols) > 2 and cols[-1] == EMPTY:
            if len(cols) == 3 and not self.version_cmd:
                break
            cols.pop()
        return "\t".join(cols)


def is_valid_name(name: str) -> bool:
    """Whether `name` may appear in the name column -- see _VALID_NAME.

    Exported so the CLI refuses a bad name at WRITE time as well as at read
    (ADR-0457).
    """
    return bool(_VALID_NAME.match(name))


def is_valid_help_cmd(value: str) -> bool:
    """Whether `value` may appear in the help_cmd column. Empty is always legal.

    A help spelling is an argv fragment whose FIRST word is dash-led (`--help
    all`, `-h full`) or the literal `help`, and every word an option or a bare
    command word. Anything else -- above all an older manifest's note sitting
    in column 6 -- is refused rather than run, at read and at write
    (ADR-0459).
    """
    if not value.strip():
        return True
    try:
        # shlex, not str.split, so this agrees with what capture actually runs.
        words = [w for w in shlex.split(value) if w]
    except ValueError:
        # An unbalanced quote. Nothing could run it, so nothing may declare it.
        return False
    if not words or not all(_HELP_CMD_WORD.match(w) for w in words):
        return False
    return words[0].startswith("-") or words[0] == "help"


def _is_repo_relative(rel: str) -> bool:
    """Relative, with no `..`: a shared manifest cannot point outside its repo."""
    if not rel or os.path.isabs(rel) or "\\" in rel or "\x00" in rel:
        return False
    return ".." not in rel.split("/")


# What each typed prefix accepts after its colon: locations (ADR-0496) and
# version sources (ADR-0497). A prefix in neither is refused.
_LOCATION_KINDS = {"conda": _CONDA_NAME.match, "repo": _is_repo_relative}
_SOURCE_KINDS = {"conda-pkg": _CONDA_NAME.match, "git-rev": _is_repo_relative}


def is_valid_location(value: str) -> bool:
    """Whether `value` may appear in column 2: PATH, `conda:<env>` or
    `repo:<dir>`. Refused at read and at write (ADR-0496, ADR-0457)."""
    if not value or value in _PATH_LOCATIONS:
        return True
    kind, sep, arg = value.partition(":")
    return bool(sep and kind in _LOCATION_KINDS and _LOCATION_KINDS[kind](arg))


def location_label(spec: "ToolSpec") -> str:
    """`path` for every PATH spelling, else the declared location."""
    return "path" if spec.location in ("",) + _PATH_LOCATIONS else spec.location


def is_valid_version_cmd(value: str) -> bool:
    """Whether `value` may be WRITTEN as a version_cmd: arguments to the tool,
    or a known source. Not checked at read, so an old manifest's `sh:` line
    stays declared and fails only its probe (ADR-0497)."""
    source = _version_source(value)
    if source is None:
        return True
    kind, arg = source
    return bool(kind in _SOURCE_KINDS and _SOURCE_KINDS[kind](arg))


def _version_source(version_cmd: str) -> tuple[str, str] | None:
    """`(kind, argument)` when version_cmd names a source, else None."""
    m = _VERSION_SOURCE.match(version_cmd)
    return (m.group(1), version_cmd[m.end():]) if m else None


def _oneline(value: str, keep_tabs: bool = False) -> str:
    """Collapse the separators so one spec is always one line, one column.

    Newlines always: the record separator. Tabs everywhere but `note`, which
    is joined to end of line (FLBK-0121).
    """
    out = value.replace("\r\n", " ").replace("\n", " ").replace("\r", " ")
    return out if keep_tabs else out.replace("\t", " ")


def _unempty(value: str) -> str:
    value = value.strip()
    return "" if value == EMPTY else value


def load_tools(root: str) -> tuple[list[ToolSpec], list[str]]:
    """Parse `.reg/tools`. Returns (specs, messages-about-malformed-lines).

    A malformed line is reported and skipped, never guessed at (ADR-0457). An
    ABSENT manifest returns ([], []); one that exists but cannot be read or
    decoded returns its error on the same channel, never an empty declaration
    (ADR-0457).
    """
    path = os.path.join(root, TOOLS_PATH)
    specs: list[ToolSpec] = []
    errors: list[str] = []
    if not os.path.exists(path):
        return [], []
    try:
        with open(path, "r", encoding="utf-8") as fh:
            for line_no, line in enumerate(fh, 1):
                line = line.rstrip("\n")
                if not line.strip() or line.lstrip().startswith("#"):
                    continue
                parts = line.split("\t")
                name = parts[0].strip()
                if not _VALID_NAME.match(name):
                    errors.append(
                        f"{TOOLS_PATH}:{line_no}: not a tool name: {name!r} "
                        "(columns are TAB-separated)")
                    continue
                if len(parts) == 1:
                    # A bare name is legal and means every default.
                    specs.append(ToolSpec(name=name))
                    continue
                location = _unempty(parts[1]) or "any"
                if not is_valid_location(location):
                    # Skipped, never searched for on PATH instead (ADR-0496).
                    errors.append(
                        f"{TOOLS_PATH}:{line_no}: column 2 is the location, and "
                        f"{location!r} is not one -- 'any' (PATH), "
                        f"'conda:<env>' or 'repo:<dir>'")
                    continue
                version_cmd = _unempty(parts[2]) if len(parts) > 2 else "--version"
                subs_raw = _unempty(parts[3]) if len(parts) > 3 else ""
                version_re = _unempty(parts[4]) if len(parts) > 4 else ""
                help_cmd = _unempty(parts[5]) if len(parts) > 5 else ""
                if not is_valid_help_cmd(help_cmd):
                    # Almost always a pre-help_cmd note now sitting in column 6.
                    # Skipped, never run as a command (ADR-0459).
                    errors.append(
                        f"{TOOLS_PATH}:{line_no}: column 6 is help_cmd, not "
                        f"note, and {help_cmd!r} is not a help spelling -- a "
                        f"manifest written before help_cmd existed needs a "
                        f"'-' inserted before its note")
                    continue
                # note is LAST and joined, so it may contain tabs.
                note = _unempty("\t".join(parts[6:])) if len(parts) > 6 else ""
                subs = tuple(s.strip() for s in subs_raw.split(",") if s.strip())
                specs.append(ToolSpec(name, location, version_cmd, subs,
                                      version_re, help_cmd, note))
    except (OSError, UnicodeDecodeError) as exc:
        return [], [f"{TOOLS_PATH}: {exc}"]
    return specs, errors


def dump_tools(specs: list[ToolSpec]) -> str:
    rows = "".join(spec.row() + "\n" for spec in sorted(specs, key=lambda s: s.name))
    return _HEADER + rows


def _field_repr(value) -> str:
    """One field, rendered for a change line. Tuples are the subcommands."""
    if isinstance(value, tuple):
        value = ",".join(value)
    return repr(value) if value else "(empty)"


def add_tools(root: str, specs: list[ToolSpec], fields=()
              ) -> tuple[int, int, list[str], list[str]]:
    """Merge specs into `.reg/tools`. (added, already-present, changes, errors).

    `fields` names the columns the caller's command line actually passed. On
    an already-declared tool only those are updated, and `changes` returns one
    line per column altered; the caller renders it (ADR-0458). The caller must
    tell "flag absent" from "flag given as empty": `--help-cmd ''` clears.

    REFUSES to write, and changes nothing on disk, when load_tools reported
    anything: rewriting from what parsed would delete the reported line
    (ADR-0457). An unwritable manifest is returned as an error, not raised.
    """
    existing, errors = load_tools(root)
    if errors:
        return 0, 0, [], errors
    by_name = {s.name: s for s in existing}
    wanted = tuple(f for f in fields if f in _UPDATABLE_FIELDS)
    added = present = 0
    changes: list[str] = []
    for spec in specs:
        current = by_name.get(spec.name)
        if current is None:
            by_name[spec.name] = spec
            added += 1
            continue
        present += 1
        for field in wanted:
            was = getattr(current, field)
            now = getattr(spec, field)
            if was == now:
                continue
            setattr(current, field, now)
            changes.append(f"{spec.name}: {field} "
                           f"{_field_repr(was)} -> {_field_repr(now)}")
    path = os.path.join(root, TOOLS_PATH)
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        atomic.atomic_write_text(path, dump_tools(list(by_name.values())))
    except OSError as exc:
        return 0, 0, [], [f"{TOOLS_PATH}: {exc}"]
    return added, present, changes, []


# Where a tool is on THIS machine only (TODO-0500): untracked, `name<TAB>location`
# rows, read by `resolve` and nothing else -- never by lint, since a commit gate
# must not depend on a file the commit does not carry. A row replaces the
# declared location here, and may name what the shared manifest never may: a
# directory only this host has, absolute or under `~`.
TOOLS_LOCAL_PATH = os.path.join(".reg", "tools.local")

# Parsed once per root and process: resolve runs once per declared tool.
_LOCAL_CACHE: dict = {}


def _is_host_dir(value: str) -> bool:
    """An absolute directory, or one under `~`: legal only in tools.local."""
    if "\x00" in value or "\\" in value:
        return False
    return value.startswith("/") or value == "~" or value.startswith("~/")


def is_valid_local_location(value: str) -> bool:
    """A tools.local location: any manifest location, or a host directory."""
    return bool(value) and (is_valid_location(value) or _is_host_dir(value))


def load_local_locations(root: str) -> tuple[dict, dict, list[str]]:
    """Parse `.reg/tools.local`: `(locations, refused, messages)`.

    `locations` maps a tool to the location this machine gives it. `refused`
    maps a tool to why its row cannot be used -- a location that is none, or
    two rows for one name -- so `resolve` refuses that tool rather than fall
    back to the declared location. An ABSENT file is `({}, {}, [])`; one that
    exists but cannot be read raises, since reading it as "no override" could
    pick the wrong environment (ADR-0457).
    """
    path = os.path.join(root, TOOLS_LOCAL_PATH)
    locations: dict[str, str] = {}
    refused: dict[str, str] = {}
    messages: list[str] = []
    if not os.path.lexists(path):
        return locations, refused, messages
    with open(path, "r", encoding="utf-8") as fh:
        lines = fh.read().splitlines()
    for line_no, line in enumerate(lines, 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        name, _, location = line.partition("\t")
        name, location = name.strip(), location.strip()
        where = f"{TOOLS_LOCAL_PATH}:{line_no}"
        if not _VALID_NAME.match(name):
            messages.append(f"{where}: not a tool name: {name!r} (columns are TAB-separated)")
            continue
        if not is_valid_local_location(location):
            why = (f"{where}: {location!r} is not a location -- 'any' (PATH), "
                   f"'conda:<env>', 'repo:<dir>', or a directory: /abs or ~/dir")
            messages.append(why)
            refused[name] = why
            continue
        if name in locations or name in refused:
            why = f"{where}: a second row for {name}; reg will not pick one"
            messages.append(why)
            refused[name] = why
            locations.pop(name, None)
            continue
        locations[name] = location
    return locations, refused, messages


def local_location(root: str, name: str) -> tuple[str, str]:
    """`(location, cause)` for `name` from tools.local: `("", "")` when no row
    names it, else the row's location, or a `bad-location:` or
    `location-unreadable:` cause that `resolve` returns as it stands."""
    key = os.path.abspath(root)
    if key not in _LOCAL_CACHE:
        try:
            _LOCAL_CACHE[key] = load_local_locations(root)
        except (OSError, UnicodeDecodeError) as exc:
            _LOCAL_CACHE[key] = exc
    loaded = _LOCAL_CACHE[key]
    if isinstance(loaded, Exception):
        return "", f"location-unreadable:{TOOLS_LOCAL_PATH}: {loaded}"
    locations, refused, _ = loaded
    if name in refused:
        return "", f"bad-location:{refused[name]}"
    return locations.get(name, ""), ""


def effective_location(root: str, spec: "ToolSpec") -> tuple[str, str]:
    """`(location, from)`: where `resolve` looks for `spec` on this machine, and
    `TOOLS_LOCAL_PATH` when tools.local decided it, else "". For the meta and
    for display; a tools.local that cannot be used reads as the declared
    location here, and `resolve` is what refuses it."""
    local, cause = local_location(root, spec.name)
    if local and not cause:
        return local, TOOLS_LOCAL_PATH
    return spec.location, ""


def find_binary(name: str) -> str | None:
    """Where `name` resolves on PATH, or None.

    The PATH half of `resolve`, and what `discover` asks of an undeclared
    name, which has no location to declare.
    """
    return shutil.which(name)


def resolve(root: str, spec: "ToolSpec") -> tuple[str | None, str]:
    """Where `spec`'s binary is: `(path, "")`, or `(None, cause)`.

    The one resolver for probe, capture and doctor. A declared location is the
    only place looked, never followed by PATH (ADR-0496); a row in
    `.reg/tools.local` replaces it on this machine, and is never followed by
    it either (TODO-0500). Causes: `not-installed`, `location-missing:`,
    `ambiguous-location:`, `location-unreadable:`, and `bad-location:` for a
    spec built in code or a tools.local row that cannot be used.
    """
    local, cause = local_location(root, spec.name)
    if cause:
        return None, cause
    loc = local or spec.location
    if loc in ("",) + _PATH_LOCATIONS:
        binary = find_binary(spec.name)
        return binary, "" if binary else "not-installed"
    if local and _is_host_dir(loc):
        bin_dir = os.path.expanduser(loc)
        binary = shutil.which(spec.name, path=bin_dir) if os.path.isdir(bin_dir) else None
        return (binary, "") if binary else (None, f"location-missing:{loc}")
    if not is_valid_location(loc):
        return None, f"bad-location:{loc}"
    kind, _, arg = loc.partition(":")
    if kind == "repo":
        bin_dir = os.path.join(os.path.abspath(root), arg)
    else:
        try:
            prefixes = _conda_env_prefixes(arg)
        except (OSError, UnicodeDecodeError) as exc:
            # Not "lists nothing", which could hide an environment or an ambiguity.
            return None, f"location-unreadable:{exc}"
        if len(prefixes) > 1:
            return None, "ambiguous-location:" + ", ".join(prefixes)
        bin_dir = os.path.join(prefixes[0], "bin") if prefixes else ""
    binary = shutil.which(spec.name, path=bin_dir) if os.path.isdir(bin_dir) else None
    return (binary, "") if binary else (None, f"location-missing:{loc}")


def _conda_env_prefixes(env: str) -> list[str]:
    """Every distinct directory that is conda environment `env` here, found by
    reading, never by running conda (ADR-0496 lists where it looks). Returned
    as first spelled, not as realpath, so `~` still abbreviates it in a meta.
    """
    roots = []
    if os.environ.get("CONDA_EXE"):
        roots.append(os.path.dirname(os.path.dirname(os.environ["CONDA_EXE"])))
    if os.environ.get("MAMBA_ROOT_PREFIX"):
        roots.append(os.environ["MAMBA_ROOT_PREFIX"])
    if env == "base":
        candidates = roots
    else:
        envs_dirs = [os.path.join(r, "envs") for r in roots]
        for var in ("CONDA_ENVS_DIRS", "CONDA_ENVS_PATH"):
            envs_dirs += [d for d in os.environ.get(var, "").split(os.pathsep) if d]
        envs_dirs.append(os.path.expanduser(os.path.join("~", ".conda", "envs")))
        candidates = [os.path.join(d, env) for d in envs_dirs]
        # The only record of an environment made with `-p`. Absent is none;
        # unreadable raises to the caller (ADR-0457).
        registry = os.path.expanduser(os.path.join("~", ".conda", "environments.txt"))
        if os.path.exists(registry):
            with open(registry, "r", encoding="utf-8") as fh:
                candidates += [p.strip() for p in fh
                               if os.path.basename(p.strip().rstrip(os.sep)) == env]
    found: dict[str, str] = {}
    for candidate in candidates:
        if os.path.isdir(os.path.join(candidate, "conda-meta")):
            found.setdefault(os.path.realpath(candidate), os.path.normpath(candidate))
    return list(found.values())


def normalize_version(text: str, version_re: str = "") -> str | None:
    """First dotted version in `text`, or None. NEVER a placeholder.

    "unknown" or "0.0.0" would compare a real capture against a fake version,
    silently, forever (P-0003); an unreadable version is fixed in the manifest
    with `version_re`. With `version_re`, the first participating group, else
    the whole match; an invalid pattern is None.
    """
    if version_re:
        try:
            rx = re.compile(version_re)
        except re.error:
            return None
        m = rx.search(text)
        if not m:
            return None
        # The first PARTICIPATING group. Not `m.group(1) if m.groups()`: that
        # hands .strip() a None for an optional leading group such as
        # `(alpha)?\s*(\d+\.\d+)`.
        captured = next((g for g in m.groups() if g is not None), None)
        return (m.group(0) if captured is None else captured).strip() or None
    m = _VERSION_RE.search(text)
    return m.group(1) if m else None


def probe_version(spec: "ToolSpec", root: str) -> tuple[str | None, str, str]:
    """Resolve the tool and read its version. Returns (version, raw, cause).

    `cause` is "" on success, and every failure mode is named rather than
    collapsed, because each calls for a different action:

      declaration defects, true on every machine, fixed in the manifest --
      `no-version-command`, `bad-version-command`, `no-version-in-output`,
      `bad-version-source`, `ambiguous-version`;

      machine state, true here and now -- `resolve`'s causes, `timeout`,
      `probe-failed` (the exec itself raised OSError), and
      `version-command-failed` (a typed source could not be read here).

    The tool runs with stdin closed (else it eats the operator's keystrokes
    until the timeout), both streams are read (banners land on either about
    equally often), and output is decoded with replacement (a latin-1 byte in
    foreign output once raised an uncaught UnicodeDecodeError). The typed
    sources are ADR-0497.
    """
    binary, cause = resolve(root, spec)
    if binary is None:
        return None, "", cause
    return _read_version(spec, root, binary)


def _read_version(spec: "ToolSpec", root: str, binary: str
                  ) -> tuple[str | None, str, str]:
    """probe_version once the binary is known. capture calls this directly,
    so the binary it probes is the binary it runs."""
    if not spec.version_cmd:
        # Its own cause: the tool was never asked, so it did not answer nothing.
        return None, "", "no-version-command"
    source = _version_source(spec.version_cmd)
    if source is not None:
        return _source_version(spec, root, binary, *source)
    try:
        # shlex, not str.split: an argument may contain a space.
        argv = [binary] + shlex.split(spec.version_cmd)
    except ValueError:
        # An unbalanced quote: a declaration defect, and nothing was run.
        return None, "", "bad-version-command"
    # errors="replace" and stdin=DEVNULL: foreign output must not traceback,
    # and the tool must not read the operator's terminal.
    try:
        proc = subprocess.run(
            argv, capture_output=True, text=True, errors="replace",
            stdin=subprocess.DEVNULL,
            timeout=PROBE_TIMEOUT, check=False,
        )
    except subprocess.TimeoutExpired:
        return None, "", "timeout"
    except OSError:
        return None, "", "probe-failed"
    # Banners land on stdout or stderr about equally often.
    raw = (proc.stdout or "") + (proc.stderr or "")
    if not raw.strip():
        # The exec succeeded and printed nothing: the tool's nature, fixed
        # only by the declaration, so not `probe-failed`.
        return None, raw, "no-version-in-output"
    version = normalize_version(raw, spec.version_re)
    if version is None:
        return None, raw, "no-version-in-output"
    return version, raw, ""


def _source_version(spec: "ToolSpec", root: str, binary: str, kind: str,
                    arg: str) -> tuple[str | None, str, str]:
    """A typed version source's answer (ADR-0497). `version_re`, when set,
    reads the source's text as it would read a tool's output."""
    if kind not in _SOURCE_KINDS or not _SOURCE_KINDS[kind](arg):
        # `sh:` lands here, and nothing is run.
        return None, "", f"bad-version-source:{kind}"
    text, raw, cause = (_conda_pkg_version(binary, arg) if kind == "conda-pkg"
                        else _git_rev(os.path.join(root, arg)))
    if cause:
        return None, raw, cause
    if spec.version_re:
        version = normalize_version(text, spec.version_re)
        return (version, raw, "") if version else (None, raw, "no-version-in-output")
    return text, raw, ""


def _conda_pkg_version(binary: str, package: str) -> tuple[str, str, str]:
    """(version, raw, cause) for `package` in the environment `<prefix>` of
    `<prefix>/bin/<tool>`. Matched on each record's `name`, since the filename
    glob `eggnog-mapper-*` also matches `eggnog-mapper-data`. raw is the
    record's path, home-relative: it lands in a committed meta."""
    prefix = os.path.dirname(os.path.dirname(binary))
    meta_dir = os.path.join(prefix, "conda-meta")
    if not os.path.isdir(meta_dir):
        return "", "", f"version-command-failed:no conda-meta/ at {prefix}"
    versions: dict[str, str] = {}
    try:
        for filename in sorted(os.listdir(meta_dir)):
            if not (filename.startswith(package + "-") and filename.endswith(".json")):
                continue
            path = os.path.join(meta_dir, filename)
            with open(path, "r", encoding="utf-8") as fh:
                record = json.load(fh)
            if record.get("name") == package and isinstance(record.get("version"), str):
                versions.setdefault(record["version"], path)
    except (OSError, ValueError) as exc:
        # A record that cannot be read may be the one asked for.
        return "", "", f"version-command-failed:{exc}"
    if not versions:
        return "", "", "no-version-in-output"
    if len(versions) > 1:
        # Never the first one found (P-0003).
        return "", "", "ambiguous-version:" + ", ".join(sorted(versions))
    (version, path), = versions.items()
    return version, _home_relative(path), ""


def _git_rev(checkout: str) -> tuple[str, str, str]:
    """(revision, raw, cause) from `git describe --always --dirty`, `-dirty`
    kept so a modified checkout is never filed under the clean revision."""
    # Under a git hook these would point `git -C` at another repo or index.
    env = {k: v for k, v in os.environ.items() if k not in (
        "GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR")}
    try:
        proc = subprocess.run(
            ["git", "-C", checkout, "describe", "--always", "--dirty"],
            capture_output=True, text=True, errors="replace",
            stdin=subprocess.DEVNULL, timeout=PROBE_TIMEOUT, check=False,
            env=env,
        )
    except subprocess.TimeoutExpired:
        return "", "", "timeout"
    except OSError:
        return "", "", "probe-failed"
    # stdout only: git's errors go to stderr.
    rev = ((proc.stdout or "").strip().splitlines() or [""])[0].strip()
    if proc.returncode != 0 or not rev:
        return "", (proc.stderr or "").strip(), (
            f"version-command-failed:git describe exited {proc.returncode}")
    return rev, rev, ""


# ---------------------------------------------------------------------------
# capture -- the installed binary's own help, filed under its own version
# ---------------------------------------------------------------------------

def capture_dir(root: str, name: str, version: str) -> str:
    """Where this tool's help for this version lives. Absolute."""
    return os.path.join(root, HELP_ROOT, name, version)


def captured_versions(root: str, name: str) -> list[str]:
    """Every version of `name` that has a directory here, sorted lexically.

    A DISPLAY list: an unreadable or absent directory is []. For a choice use
    newest_capture, and for "is it complete" is_captured.
    """
    base = os.path.join(root, HELP_ROOT, name)
    try:
        return sorted(d for d in os.listdir(base)
                      if os.path.isdir(os.path.join(base, d)))
    except OSError:
        return []


def is_captured(root: str, name: str, version: str) -> bool:
    """Whether a FINISHED capture exists for `name` at `version`.

    The predicate is the META sidecar, never the directory (ADR-0117). One
    function, so capture()'s skip and the flag check's choice cannot drift.
    """
    if not version:
        return False
    return os.path.isfile(os.path.join(capture_dir(root, name, version), META_NAME))


def sub_filename(sub: str) -> str:
    """'cache delete' -> 'cache-delete.txt'.

    Slugified, because a subcommand path is several words and a space in a
    filename is a trap for every consumer downstream.
    """
    slug = re.sub(r"[^A-Za-z0-9]+", "-", sub.strip()).strip("-").lower()
    return f"{slug or 'root'}.txt"


def _version_is_path_safe(version: str) -> bool:
    """Whether `version` may be used as a directory name.

    The version is read out of FOREIGN output and becomes a path component, so
    a separator in it would write outside the tree (`docs/help/x/../../etc`).
    Only a `version_re` override can produce one; the check is deliberately
    narrow, and what it refuses is refused loudly.
    """
    if not version or version in (".", ".."):
        return False
    return not any(c in version for c in ("/", os.sep, "\\", "\x00", "\n"))


def _default_spellings() -> list[list[str]]:
    """`_HELP_ARGS` as argv fragments -- a fresh list per call, so a caller that
    appends to one cannot change what the next capture tries."""
    return [[arg] for arg in _HELP_ARGS]


def _help_spellings(spec: "ToolSpec") -> list[list[str]] | None:
    """What to try for `spec`'s ROOT help. None when the declaration is broken.

    Empty help_cmd: the default spellings, in order. A declared help_cmd
    REPLACES that list, never extends it -- falling through to `--help` would
    silently produce the abridged capture it exists to reject (ADR-0467).
    Root only: a subcommand always uses the defaults. An unsplittable value is
    None, not a fallback, like `bad-version-command`.
    """
    if not spec.help_cmd:
        return _default_spellings()
    try:
        words = [w for w in shlex.split(spec.help_cmd) if w]
    except ValueError:
        return None
    return [words] if words else None


def _run_help(binary: str, argv_tail: list[str],
              spellings: list[list[str]]) -> tuple[str, list[str]] | None:
    """Try each spelling in turn; return (text, argv) for the first that
    produces output. None when every spelling comes back empty.

    Run as probe_version runs a tool -- stdin closed, both streams read,
    errors="replace" -- and the exit status is ignored, since many tools print
    usage and exit 1 or 2.
    """
    for words in spellings:
        argv = [binary] + argv_tail + words
        try:
            proc = subprocess.run(
                argv, capture_output=True, text=True, errors="replace",
                stdin=subprocess.DEVNULL,
                timeout=PROBE_TIMEOUT, check=False,
            )
        except (subprocess.TimeoutExpired, OSError):
            continue
        text = (proc.stdout or "") + (proc.stderr or "")
        if text.strip():
            return text, argv
    return None


def capture(root: str, spec: "ToolSpec", *, force: bool = False
            ) -> tuple[str | None, list[str], str]:
    """Capture help for `spec` at its installed version.

    Returns (version, relative paths written, cause). `cause` is "" on success;
    every refusal names itself, the way probe_version's do.

    A version directory is left finished or absent, never half-written:
    nothing is written until every target has been read and measured; an
    existing directory is replaced, never written over; a failed write removes
    the directory; and the meta is written LAST. Anything else breaks the
    meta-as-marker rule (ADR-0117): a meta beside missing or stale help files
    reads to the flag check as a complete capture (CONS-0109).
    """
    # Both foreign-derived path components are checked, not just the version:
    # `which("../../evil")` resolves against the CWD, and a failure path below
    # removes a directory it computed. The callers validate too; this is
    # insurance.
    if not is_valid_name(spec.name):
        return None, [], f"unsafe-name:{spec.name!r}"

    # Re-checked here for the same reason: a declaration defect, with its own
    # cause (ADR-0467).
    spellings = _help_spellings(spec)
    if spellings is None:
        return None, [], "bad-help-command"

    # A filename collision (`--sub root` onto root.txt, `--sub "cache delete"`
    # onto `--sub cache-delete`) is a property of the declaration, so it is
    # refused, naming both sides, before anything runs.
    targets: list[tuple[str, list[str], list[list[str]]]] = [
        ("root.txt", [], spellings)]
    for sub in spec.subcommands:
        if sub == ROOT_GOVERNS:
            continue  # a statement about the root capture, not a subcommand
        targets.append((sub_filename(sub), sub.split(), _default_spellings()))
    claimed: dict[str, str] = {}
    for filename, tail, _spellings in targets:
        label = " ".join(tail) or "(the tool itself)"
        if filename in claimed:
            return None, [], (f"filename-collision:{filename}: "
                              f"{claimed[filename]!r} and {label!r}")
        claimed[filename] = label

    # Resolved once: the binary whose version names the directory is the
    # binary whose help fills it.
    binary, cause = resolve(root, spec)
    location, location_from = effective_location(root, spec)
    if binary is None:
        return None, [], cause
    version, raw, cause = _read_version(spec, root, binary)
    if version is None:
        # No version, no directory name: never filed under "unknown" (P-0003).
        return None, [], cause
    if not _version_is_path_safe(version):
        return None, [], f"unsafe-version:{version!r}"

    out_dir = capture_dir(root, spec.name, version)
    meta_path = os.path.join(out_dir, META_NAME)
    if is_captured(root, spec.name, version) and not force:
        return version, [], "already-captured"

    gathered: list[tuple[str, str, bytes, list[str]]] = []
    for filename, tail, target_spellings in targets:
        result = _run_help(binary, tail, target_spellings)
        if result is None:
            # One silent subcommand is not a failed capture; the absent file
            # is the honest record, and the meta names what was captured.
            continue
        text, argv = result
        blob = text.encode("utf-8")
        if len(blob) > CAPTURE_MAX_BYTES:
            return version, [], f"too-large:{filename}:{len(blob)}"
        gathered.append((filename, text, blob, argv))

    if not gathered:
        # A meta with no help would read as already-captured on every later run.
        return version, [], "no-help-output"

    # Imported before the `try`, because its `except` names
    # frontmatter.FrontmatterError.
    from . import frontmatter

    written: list[str] = []
    digests: list[str] = []
    argvs: list[str] = []
    try:
        # Replaced, never written over: no stale subcommand file, and nothing
        # inherited from an interrupted run.
        if os.path.isdir(out_dir):
            shutil.rmtree(out_dir)
        os.makedirs(out_dir, exist_ok=True)
        for filename, text, blob, argv in gathered:
            path = os.path.join(out_dir, filename)
            atomic.atomic_write_text(path, text)
            written.append(anchors.norm_rel(os.path.relpath(path, root)))
            digests.append(f"{filename}:{hashlib.sha256(blob).hexdigest()}")
            # argv[0] is abbreviated like `binary`; the rest is a help spelling.
            argvs.append(" ".join([_home_relative(argv[0])] + list(argv[1:])))

        meta = {
            "tool": spec.name,
            "version": version,
            "version_raw": raw.strip().splitlines()[0] if raw.strip() else "",
            "binary": _home_relative(binary),
            # Where the binary was looked for and where the version came from,
            # so a reader can tell an environment's help from PATH's (ADR-0496).
            "location": _location_for_meta(location),
            # Only when this machine's tools.local decided it (TODO-0500).
            **({"location_from": location_from} if location_from else {}),
            "version_source": spec.version_cmd,
            "argv": argvs,
            "sha256": digests,
            "captured": datetime.date.today().isoformat(),
            "host": socket.gethostname(),
        }
        # Rendered before anything reaches disk: a refused render must not
        # leave a zero-byte meta that reads as captured.
        meta_text = _render_meta(meta)
        atomic.atomic_write_text(meta_path, meta_text)
    except (OSError, frontmatter.FrontmatterError) as exc:
        # Reported, not raised, and everything under out_dir is this call's,
        # so removing it is exact. FrontmatterError is a ValueError the OSError
        # clause would miss: `version_raw` is arbitrary tool output.
        shutil.rmtree(out_dir, ignore_errors=True)
        return version, [], f"write-failed:{exc}"
    written.append(anchors.norm_rel(os.path.relpath(meta_path, root)))
    return version, written, ""


def _location_for_meta(location: str) -> str:
    """`path` for every PATH spelling, a host directory with `~` for $HOME (the
    meta is committed, as `_home_relative` says), else the location itself."""
    if location in ("",) + _PATH_LOCATIONS:
        return "path"
    if _is_host_dir(location):
        return _home_relative(os.path.expanduser(location))
    return location


def _home_relative(path: str) -> str:
    """`/home/me/bin/uv` -> `~/bin/uv`; anything outside $HOME unchanged.

    The meta is COMMITTED: an absolute home path would put one machine's
    username in history and make the same capture differ across machines,
    while `~` still records that the binary was user-local. Textual and
    one-way (nothing executes the field); `$HOME` unset or `/` leaves every
    path alone.
    """
    home = os.path.expanduser("~")
    if not home or home == os.sep or not os.path.isabs(home):
        return path
    if path == home or path.startswith(home + os.sep):
        return "~" + path[len(home):]
    return path


def _render_meta(meta: dict) -> str:
    """Render the meta sidecar in the same header subset a record uses.

    Checked by a parse-back, since `reg tool flags` reads it with
    `frontmatter.parse_file` (ADR-0149). The function-level import is only
    history: reglib was once flat modules on sys.path.
    """
    from . import frontmatter
    return frontmatter.render_checked(meta, "")


# ---------------------------------------------------------------------------
# flags -- the invocations in the tree, checked against the capture
# ---------------------------------------------------------------------------

# Long flags only: a one-letter flag collides with everything (`-i` inside
# `-if`, inside a filename, and three tools' opposite meanings). The lookbehind
# stops `--foo=--bar` and `----x` producing phantoms; `=` joined it only on
# 2026-10-04, until when `--bar` was read as a flag (ASMP-0521). Read whole
# past an underscore or a capital, on the capture and the invocation alike, or
# `--max_target_seq` reads as `--max` on both sides and passes (TODO-0507).
_LONG_FLAG_RE = re.compile(r"(?<![A-Za-z0-9_=-])(--[A-Za-z][A-Za-z0-9_-]*)")

# Command position, never "anywhere on the line" (ASMP-0521). Four layers:
#  1. a separator opening a command: line start, | & ; ( $( , a LONE backtick,
#     or a `{` group. Backtick and `{` were once missing, so ``x=`curl ...` ``
#     and `{ curl ...; }` went unchecked. A RUN of backticks is a Markdown
#     fence: admitting it proposed ```` ```cpp ```` 74 times from six files
#     with no C++ in them. `{` needs no `$` or quote before it and whitespace
#     after: a bare `{` read every `${var}` as a command (hundreds of
#     candidates), and `awk '{ printf ... }'` proposed `printf`;
#  2. repeated keyword prefixes (`if`, `while`, `env`, ...): `if ! curl` names
#     curl, and real spellings stack (`env FOO=1 nohup cmd`). Each alternative
#     consumes a literal before `\s+`, so the nesting cannot backtrack;
#  3. `!`, then `sudo`, in the shell's order;
#  4. leading NAME=value assignments.
_CMD_POS = (
    r"(?:^|[|&;(]|(?<!`)`(?!`)|\$\(|(?<![$'\"])\{(?=\s))\s*"
    r"(?:\b(?:if|then|else|elif|do|while|until|time|exec|command|nohup|xargs|env)\s+)*"
    r"(?:!\s*)?(?:sudo\s+)?(?:[A-Za-z_][A-Za-z0-9_]*=\S*\s+)*"
)

# Where a command's arguments STOP. ONE constant for flag extraction and
# _subcommand_of, so one Invocation cannot disagree with itself (ASMP-0521):
# with two sets, `mytool --alpha 2>/dev/null || jq --raw-output` named no
# subcommand yet filed `--raw-output` against mytool. `$(` needs no entry
# because `(` is in the set; `<` and `>` because a redirect is no argument.
_CMD_BOUNDARY = "|;&<>()`"


def _cut_at_boundary(tail: str) -> str:
    """`tail` up to the first boundary character outside quotes.

    Quote-aware: a separator inside quotes is data. Substitution-aware: a `$(`
    opens a depth its `)` closes and a backtick pair is skipped whole, so a
    flag after `$(date)` is still read (cutting there silenced every flag
    after a substitution); an unpaired backtick cuts. Naive on backslash
    escapes and unterminated quotes, which read to end of line (ASMP-0521).
    """
    quote = ""
    depth = 0
    i = 0
    while i < len(tail):
        ch = tail[i]
        if quote:
            if ch == quote:
                quote = ""
        elif ch in "'\"":
            quote = ch
        elif ch == "$" and tail.startswith("$(", i):
            depth += 1
            i += 1
        elif depth and ch == "(":
            depth += 1
        elif depth and ch == ")":
            depth -= 1
        elif ch == "`":
            close = tail.find("`", i + 1)
            if close == -1:
                return tail[:i]
            i = close
        elif ch in _CMD_BOUNDARY:
            return tail[:i]
        i += 1
    return tail


# What may be read as a SUBCOMMAND: deliberately narrow, since a false one
# silences the line. TWO or more characters, so a short flag's one-letter value
# (`find -type f`) is never read as one (ASMP-0521). While single letters
# passed, `find d` x36 and `find f` x35 were filed, each printing the harmful
# remedy `reg tool add find --sub f`. The cost, a one-letter subcommand, widens.
_SUBCOMMAND_WORD = re.compile(r"^[a-z][a-z0-9]+(?:-[a-z0-9]+)*$")


def _subcommand_of(tail: str) -> str:
    """The subcommand word in the text after a tool name, or "".

    Looks PAST short flags (`git -C "$dir" describe`), and STOPS at the first
    long flag (its value is not a subcommand) and at the first shell separator
    (what follows is another command: `curl -sfL "$u" | head -1` once named
    `head`). `git --no-pager log` therefore names none and widens
    (ASMP-0521). Taking the first non-flag word instead read `git -C "$dir"`
    as subcommand `"$dir"` and reported `--tags` as wrong (ASMP-0108).
    """
    for word in tail.split():
        if word.startswith("--"):
            break
        if any(c in word for c in _CMD_BOUNDARY):
            break
        if word.startswith("-"):
            continue
        if _SUBCOMMAND_WORD.match(word):
            return word
    return ""


@dataclass
class Invocation:
    path: str
    line_no: int
    tool: str
    subcommand: str
    flags: tuple[str, ...]
    text: str


def extract_invocations(text: str, names, path: str = "",
                        langset: str | None = None, tables=langset_mod.DEFAULTS) -> list["Invocation"]:
    """Lines that invoke one of `names`, with the long flags on them.

    Which lines are read is `langset.iter_code_lines`' answer; `langset` is
    passed in because the caller has resolved the repo root. The flags are
    the ones on THIS command: the tail is cut at the first unquoted separator
    (ASMP-0521), and every long flag before it is attributed to the tool
    (ASMP-0481).
    """
    known = {n: re.compile(_CMD_POS + re.escape(n) + r"(?![A-Za-z0-9_.-])")
             for n in names}
    out: list[Invocation] = []
    for line_no, line in langset_mod.iter_code_lines(text, langset, tables):
        for name, rx in known.items():
            m = rx.search(line)
            if not m:
                continue
            tail = _cut_at_boundary(line[m.end():])
            # In the order written, and once each: the same wrong flag twice on
            # one line is one mistake.
            flags = tuple(dict.fromkeys(_LONG_FLAG_RE.findall(tail)))
            sub = _subcommand_of(tail)
            out.append(Invocation(path, line_no, name, sub, flags, line.strip()[:120]))
    return out


def newest_capture(root: str, name: str) -> str:
    """Highest captured version, by numeric tuple where possible. "" if none.

    NOT `captured_versions(...)[-1]`, which is lexical: "1.10.0" would sort
    below "1.9.0" and a 1.10 tool be checked against the 1.9 capture. A
    version that is not all-numeric sorts BELOW every numeric one, so a stray
    `2.0-rc1` cannot outrank `3.1.0`; alone, it still wins over nothing. Among
    themselves those are ordered by their meta's `captured:` date, since a
    git revision has no order of its own, and one with no meta counts as the
    newest (ADR-0498). The result may be unfinished -- ask is_captured
    (ADR-0117).
    """
    versions = captured_versions(root, name)
    if not versions:
        return ""

    def numeric(v: str):
        try:
            return tuple(int(p) for p in v.split("."))
        except ValueError:
            return None

    others = [v for v in versions if numeric(v) is None]
    # Read only when there is an order to decide: the hook calls this.
    dates = ({v: _captured_on(root, name, v) for v in others}
             if len(others) > 1 else {})

    def key(v: str):
        n = numeric(v)
        return (1, n, "", v) if n is not None else (0, (), dates.get(v, ""), v)

    return sorted(versions, key=key)[-1]


def _captured_on(root: str, name: str, version: str) -> str:
    """The `captured:` date in a capture's meta. A meta that is absent or
    unreadable sorts above every date: an unfinished capture is the newest,
    so the tool drops out rather than falling back (ADR-0117, ADR-0498)."""
    undated = "\uffff"
    try:
        with open(os.path.join(capture_dir(root, name, version), META_NAME),
                  "r", encoding="utf-8") as fh:
            lines = fh.read().splitlines()
    except (OSError, UnicodeDecodeError):
        return undated
    for line in lines:
        if line.startswith("captured:"):
            return line.split(":", 1)[1].strip().strip("'\"") or undated
    return undated


def finished_captures(root: str, names) -> dict[str, str]:
    """``{name: newest FINISHED capture}``, omitting every name that has none.

    The one predicate for "help on disk we may quote", shared by `reg tool
    flags` and the hook's tools block. A tool whose newest directory is
    half-written drops out rather than falling back to an older capture
    (ADR-0117).
    """
    out: dict[str, str] = {}
    for name in names:
        candidate = newest_capture(root, name)
        if is_captured(root, name, candidate):
            out[name] = candidate
    return out


#: In the subcommands column: the tool's ROOT help governs every subcommand not
#: captured on its own, for tools like systemctl whose `<sub> --help` prints the
#: root help verbatim (TODO-0112). A declaration, never a default: widening to
#: the root help unasked is what made `git config --global` a false finding
#: (ASMP-0108).
ROOT_GOVERNS = "*"


def capture_flags(root: str, name: str, version: str,
                  sub: str = "", root_governs: bool = False) -> set[str] | None:
    """Every long flag mentioned in a tool's capture, or None for "no basis".

      no subcommand named     -- every captured .txt for the version.
      subcommand captured     -- that file plus root.txt, since a global flag
                                 may follow the subcommand.
      subcommand NOT captured -- None: the help that governs the line was not
                                 consulted (ASMP-0108). Unless the tool
                                 declares `*` (`root_governs`): then root.txt
                                 alone (TODO-0112).

    None and set() are different answers and the caller must keep them apart:
    None is a GAP to report, an empty set is "looked, and found no long flag"
    (ASMP-0108).
    """
    base = capture_dir(root, name, version)
    if not os.path.isdir(base):
        # No file, so no basis: None, never set(). Unreachable from today's
        # caller, which passes an is_captured version; kept for the next one.
        return None
    if sub:
        candidate = sub_filename(sub)
        if os.path.isfile(os.path.join(base, candidate)):
            wanted = [candidate, "root.txt"]
        elif root_governs and os.path.isfile(os.path.join(base, "root.txt")):
            wanted = ["root.txt"]
        else:
            return None
    else:
        try:
            wanted = [f for f in os.listdir(base) if f.endswith(".txt")]
        except OSError:
            # A directory we could not read is a help we did not consult.
            return None
    found: set[str] = set()
    for filename in wanted:
        try:
            with open(os.path.join(base, filename), "r", encoding="utf-8") as fh:
                found.update(_LONG_FLAG_RE.findall(fh.read()))
        except (OSError, UnicodeDecodeError):
            continue
    return found


# ---------------------------------------------------------------------------
# discover -- the commands in the tree that nobody declared
# ---------------------------------------------------------------------------

def toolsets_dir() -> str:
    """Where trivial.conf lives. Explicit-path-first, like every other resolver
    here: this runs under pre-commit and hooks, where PATH is not reliable.
    `REG_TOOLSETS_DIR` exists so tests never read the shipped set."""
    env = os.environ.get("REG_TOOLSETS_DIR")
    if env:
        return env
    return shipped.shipped_dir("toolsets")


def load_trivial(extra=None) -> tuple[set[str], list[str]]:
    """The shipped denylist PLUS the project's `tool_ignore`. (names, errors).

    Additive, never replacing, and an unreadable trivial.conf is RETURNED as
    an error rather than raised or swallowed. No `root` parameter: the
    toolsets directory is reg's own (ADR-0464).
    """
    names: set[str] = set()
    errors: list[str] = []
    path = os.path.join(toolsets_dir(), "trivial.conf")
    try:
        with open(path, "r", encoding="utf-8") as fh:
            for line in fh:
                line = line.strip()
                if line and not line.startswith("#"):
                    names.add(line)
    except OSError as exc:
        errors.append(f"trivial set unreadable at {path}: {exc} -- every shell "
                      f"builtin and coreutil will be proposed")
    for name in (extra or []):
        if name:
            names.add(str(name))
    return names, errors


# A command word in command position, reusing `_CMD_POS` so `tool flags` and
# `tool discover` agree on what an invocation is. Lower-case initial and two
# characters minimum are noise control: an ALL-CAPS word there is nearly
# always a variable, a single letter an option fragment (ASMP-0521). A second
# copy of `_CMD_POS` would drift, and flags would check lines discover never
# proposed.
_DISCOVER_WORD = re.compile(_CMD_POS + r"([a-z][a-z0-9_.-]{1,30})(?![A-Za-z0-9_.-])")


def discover(root: str, paths, declared, trivial,
             langset_fallback=None, tables=langset_mod.DEFAULTS) -> dict[str, int]:
    """Undeclared, non-trivial command words in `paths`. Returns name -> count.

    Heuristic by construction, so it proposes and never asserts. Every
    candidate is returned, binary or not; hiding the binary-less ones by
    default is the caller's (ADR-0107). The count is USES, not files, and is
    what `--min-uses` is a floor on. An unreadable file is skipped.
    """
    counts: dict[str, int] = {}
    for rel in paths:
        try:
            with open(os.path.join(root, rel), "r", encoding="utf-8") as fh:
                text = fh.read()
        except (OSError, UnicodeDecodeError):
            continue
        # Per file: the comment opener is a property of the LANGUAGE.
        ls = langset_mod.langset_for_path(rel, root, langset_fallback, tables)
        for _line_no, line in langset_mod.iter_code_lines(text, ls, tables):
            for name in _DISCOVER_WORD.findall(line):
                if name in declared or name in trivial:
                    continue
                counts[name] = counts.get(name, 0) + 1
    return counts
