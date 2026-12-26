#!/usr/bin/env python3
"""doctor.py -- how this registry is configured, and where it has drifted.

Reports, NEVER repairs. The reason is not politeness: a check that silently
fixes things trains you to stop reading it, and then the one finding that
mattered scrolls past unread. Nothing here writes, forks a subprocess, or opens a socket.

FOUR SEVERITIES, and the split that matters is `info` against `warn`. `info` is
a fact worth knowing that is not a defect -- a deliberate configuration, or a
tool this machine happens not to have -- and it must NEVER move the exit code. A
permanent `rc=1` on a shipped default is how a check teaches you to stop reading
it, which is the failure one paragraph up arriving by a different route. `warn`
is drift one command clears. `fail` is something silently not working.

`run` returns exactly one Finding per check, always in the same order, always
under the same slug -- so `--json` has a stable set of keys and a dashboard can
diff two runs. A check with nothing to say still reports `ok`; silence about a
check that ran is indistinguishable from a check that was dropped.

THREE THINGS ARE PASSED IN rather than imported: the hook's state directory,
the path that directory would occupy, and a closure that renders and diffs the
rules files. All live in reg.py, and `reglib/` modules do not import reg.py -- the
same shape `render.plan(store, targets, piece_fn)` already uses, and what lets
this module be exercised against a fixture that has none of the three.
"""
from __future__ import annotations

import os
import re
import time
from dataclasses import dataclass, field

from . import anchors
from . import budget as budget_mod
from . import frontmatter
from . import langset as langset_mod
from . import render as render_mod
from . import store as store_mod

__all__ = ["OK", "INFO", "WARN", "FAIL", "SEVERITY_ORDER", "Finding", "worst",
           "check_config", "check_schema", "check_render", "check_verify",
           "check_budget", "check_langset", "check_hook_state", "check_tools",
           "check_gate", "check_claude_hook", "check_claude_links",
           "check_codex_hook", "check_agy_hook", "check_hermes_plugin",
           "check_pi_extension", "check_minimax_hook", "check_legacy_docs",
           "RENDER_PATHS_SHOWN", "LANGSET_PATHS_SHOWN", "TOOLS_NAMES_SHOWN",
           "run"]

OK, INFO, WARN, FAIL = "ok", "info", "warn", "fail"

#: Ascending. `>= SEVERITY_ORDER[WARN]` is the one exit-code test.
SEVERITY_ORDER = {OK: 0, INFO: 1, WARN: 2, FAIL: 3}


@dataclass
class Finding:
    """One check's answer.

    `summary` is one line and is the whole finding for a reader skimming.
    `detail` is zero or more lines of evidence, printed indented. `remedy` is an
    exact command or an exact edit, never "investigate" -- a remedy the reader
    has to translate is one they will not run.
    """
    check: str
    severity: str
    summary: str
    detail: list = field(default_factory=list)
    remedy: str = ""


def worst(findings) -> str:
    """The highest severity present, or OK over an empty list."""
    return max((f.severity for f in findings),
               key=lambda s: SEVERITY_ORDER[s], default=OK)


def _config_meta(store) -> dict:
    """The raw `.reg/config` mapping, exactly as written -- or `{}`.

    By the time doctor sees a `Config`, every value has been normalised and
    every bad one silently replaced by its default, so a check that wants to
    report on what the file SAYS has to go back to the file. Two checks do, and
    they must agree about it -- `check_schema` reporting `ok` over a value
    `check_config` had just said it could not parse is precisely the disagreement
    this one read removes.

    An unreadable config yields `{}`: every other command has already refused it
    by name, and doctor does not repeat the refusal.
    """
    path = os.path.join(store.root, store_mod.CONFIG_PATH)
    if not os.path.isfile(path):
        return {}
    try:
        meta, _body = frontmatter.parse_file(path, fenced=False)
    except frontmatter.FrontmatterError:
        return {}
    return meta if isinstance(meta, dict) else {}


def check_config(store) -> Finding:
    """Did `Config` ignore anything it was given?

    `Config` is parsed by the retrieval hook on every prompt, so almost every
    malformed entry is NOTED and ignored rather than raised over -- taking the
    whole retrieval layer down over a typo in a display policy would be the
    worse trade. The cost of that trade is that a misspelt key is invisible:
    `verify: enabld` reads as disabled, and the only symptom is output that
    looks exactly like the default. This is where the notes are read out.

    THE NOTES ARE ONLY HALF OF IT, and the missing half is the worse one.
    `Config` notes a bad VALUE of a key it knows; a key whose NAME it does not
    know produces nothing at all, because `merged.update(data)` accepts any key
    and nothing ever reads it again. `render_targts: claude` therefore printed
    "every key understood" beside "render_targets is unset", rc 0 -- the typo
    invisible and its consequence framed as a deliberate choice. So the key
    names are compared against `DEFAULT_CONFIG` HERE, and deliberately not in
    `Config`: that class is parsed by the hook on every prompt, and making it
    stricter would risk taking retrieval down over a forward-compatible key a
    newer reg writes. A claim checked on request belongs in the command run on
    request.
    """
    notes = list(store.config.notes)
    unknown = sorted(k for k in _config_meta(store) if k not in store_mod.DEFAULT_CONFIG)
    if not notes and not unknown:
        return Finding("config", OK, ".reg/config parsed with every key understood")

    problems, detail, remedies = [], list(notes), []
    if notes:
        problems.append(f"{len(notes)} entry/entries were ignored")
        remedies.append("correct the entry in .reg/config; an ignored key is "
                        "silently the default")
    if unknown:
        problems.append(f"{len(unknown)} key name(s) are not recognised")
        detail += [f"unrecognised key: {k}" for k in unknown]
        detail.append("An unrecognised key is read, kept and never consulted, so "
                      "whatever it was meant to configure is still at its default.")
        remedies.append("correct the key name in .reg/config -- known keys: "
                        + ", ".join(sorted(store_mod.DEFAULT_CONFIG)))
    return Finding(
        "config", WARN,
        ".reg/config: " + "; ".join(problems),
        detail=detail,
        remedy="; ".join(remedies),
    )


def check_schema(store) -> Finding:
    """Is the record schema declared, and how does it compare to this reg's?

    An ABSENT key reads as the running reg's own schema, so every registry that
    predates the key keeps working -- correct, and therefore `info`. What it
    costs is the gate itself: a registry cannot refuse an older reg by name
    until it says which schema it was written against, so the protection runs
    FORWARD ONLY, from the release that introduced the key. A reg older than
    that ignores `schema:` entirely.

    NEITHER A HIGHER NOR AN UNPARSEABLE declared schema reaches here: `Config`
    refuses both by name, and every command reports that refusal as a one-line
    message. So the value read below is always a value that loaded, and there is
    deliberately NO unparseable branch. There was one for a day: doctor reported
    `store.config.schema` after testing only whether the key was PRESENT, so
    `schema: one` printed `[ok] record schema 1 matches this reg` beneath
    `check_config` saying it could not parse that value. Handling it here would
    have made doctor report calmly on a number nobody wrote; the fix is that
    `Config` no longer invents one.
    """
    declared = store.config.schema
    running = store_mod.SCHEMA_VERSION
    if _config_meta(store).get("schema") is None:
        return Finding(
            "schema", INFO,
            f"no `schema:` in .reg/config; it reads as this reg's own ({running})",
            detail=["Nothing is broken -- but a NEWER registry cannot refuse an older",
                    "reg by name until the key is written, so the gate protects forward",
                    "only, from the release that introduced it."],
            remedy=f"add `schema: {running}` to .reg/config",
        )
    if declared < running:
        return Finding(
            "schema", INFO,
            f"registry declares record schema {declared}; this reg reads {running}",
            detail=["Older is always readable; only a HIGHER declared schema is refused."],
        )
    return Finding("schema", OK, f"record schema {declared} matches this reg")


#: How many paths to name per render category before the count stands alone.
RENDER_PATHS_SHOWN = 5


def check_render(store, render_diff=None) -> Finding:
    """Are the rendered rules files configured, valid and current?

    `render_targets` UNSET is `info`, not a finding. It is a real choice --
    retrieval can run entirely through the hook, and the rendered files are the
    half that reaches a clone which never runs reg -- and a doctor that returned
    1 forever over a shipped default is a doctor nobody runs. What it must still
    say is the consequence: the blocking pre-commit hook runs `reg render
    --check`, and with no targets that check passes over nothing.

    `render_diff` is a closure the caller supplies, because rendering needs
    reg.py's compact renderer and `reglib/` does not import reg.py.
    """
    targets = list(store.config.render_targets)
    if not targets:
        return Finding(
            "render", INFO,
            "render_targets is unset; `reg render --check` is a no-op",
            detail=["The blocking pre-commit hook runs `reg render --check`, so with no",
                    "targets it checks nothing. Rendered rules files are the half of",
                    "retrieval that reaches a clone which never runs reg."],
            remedy="add `render_targets:` to .reg/config -- "
                   + ", ".join(sorted(render_mod.targets_for(store.config))),
        )
    known = render_mod.targets_for(store.config)
    unknown = [t for t in targets if t not in known]
    if unknown:
        return Finding(
            "render", FAIL,
            f"unknown render target(s): {', '.join(unknown)}",
            detail=[f"known targets: {', '.join(sorted(known))}",
                    "`reg render` refuses outright, so nothing is being rendered."],
            remedy="correct `render_targets:` in .reg/config",
        )
    if render_diff is None:
        return Finding("render", INFO,
                       f"render_targets: {', '.join(targets)} (not compared here)")
    try:
        d = render_diff(targets)
    except render_mod.BlockError as exc:
        return Finding("render", FAIL, "a rendered index file cannot be updated",
                       detail=[str(exc)], remedy="fix the block's marker lines by hand")
    if d.clean:
        return Finding("render", OK,
                       f"rendered files current for {', '.join(targets)} "
                       f"({d.ok} file(s))")
    groups = (("stale", d.stale), ("missing", d.missing), ("orphan", d.orphans))
    summary = ", ".join(f"{len(items)} {label}" for label, items in groups if items)
    detail = []
    for label, items in groups:
        detail += [f"{label}: {rel}" for rel in items[:RENDER_PATHS_SHOWN]]
        if len(items) > RENDER_PATHS_SHOWN:
            detail.append(f"{label}: ... and {len(items) - RENDER_PATHS_SHOWN} more")
    return Finding(
        "render", WARN,
        f"rendered files out of date for {', '.join(targets)}: {summary}",
        detail=detail, remedy="reg render",
    )


def check_verify(store) -> Finding:
    """Is the check runner on, and how much of the registry is falsifiable?

    Both states are `info` or better. `disabled` is the shipped default and the
    safe one -- a `check` is repository-supplied code that the runner executes
    -- so it is reported, not complained about. What the reader needs either way
    is the COUNT: a registry where three records in three hundred carry a
    `check:` has a runner with almost nothing to run, and that is invisible from
    the mode alone.
    """
    total = len(store.records)
    with_check = sum(1 for rec in store.records
                     if str(rec.meta.get("check", "") or "").strip())
    if store.config.verify_mode != "enabled":
        return Finding(
            "verify", INFO,
            f"verify is disabled; `reg verify` prints the commands and runs none "
            f"({with_check} of {total} record(s) carry a `check:`)",
            detail=["A `check` is repository-supplied code and the runner executes it,",
                    "so reading them all first is the precondition, not a formality."],
            remedy="`reg verify --all --print-only`, then `verify: enabled` in .reg/config",
        )
    # The timeout is named because it decides what "UNEVALUABLE" means: a
    # registry whose checks outgrow it reports each one as a separate failure,
    # which reads as N defects rather than one setting (TODO-0344).
    return Finding(
        "verify", OK,
        f"verify is enabled; {with_check} of {total} record(s) carry a `check:`, "
        f"each killed after {store.config.verify_timeout}s")


def check_budget(store) -> Finding:
    """Is the prose-budget ratchet's baseline current?

    `lint` already reports every stale entry, one warning each, which is the
    right shape for a commit gate and the wrong shape for a status report -- a
    screenful of them is wallpaper, and wallpaper is what the ratchet exists to
    stop the budget rule from becoming. So this is a SUMMARY that points back
    at lint, plus the one state lint cannot report: a baseline sitting on disk while
    `field_budget: 0` means nothing consults it and nothing prunes it, and
    turning the budget back on would make every entry that has drifted since a
    blocking `field-too-long-new`.
    """
    root = store.root
    limit = store.config.field_budget
    baseline_path = os.path.join(root, budget_mod.BASELINE_PATH)
    held = len({k for k in budget_mod.load_baseline(root) if k[1] != "body"}) \
        if os.path.isfile(baseline_path) else 0
    if not limit:
        if held:
            return Finding(
                "budget", WARN,
                f"field_budget is 0 but {budget_mod.BASELINE_PATH} still holds "
                f"{held} entry/entries",
                detail=["The rule is off, so nothing consults the baseline and nothing",
                        "prunes it. Turning the budget back on would make every entry",
                        "that has drifted since a blocking `field-too-long-new`."],
                remedy=f"set a field_budget in .reg/config, or remove the `<id> <field>` "
                       f"lines from {budget_mod.BASELINE_PATH} (keep `<id> body` lines)",
            )
        if not store.config.body_budget:
            return Finding("budget", INFO,
                           "field_budget and body_budget are 0; the budget ratchets are off")

    over_keys = {o.key for o in budget_mod.over_budget(store)}
    base = budget_mod.load_baseline(root)
    new = sorted(over_keys - base)
    # `<ID> body` entries belong to the body budget, which only ever warns: a
    # new long body is not a FAIL, and a body entry is stale only against the
    # bodies that are over budget (and never while body_budget is 0).
    body_base = {k for k in base if k[1] == "body"}
    body_over = {o.key for o in budget_mod.body_over_budget(store)}
    stale = sorted((base - body_base - over_keys)
                   | ((body_base - body_over) if store.config.body_budget else set()))
    if new:
        detail = [f"{rid} {fld}" for rid, fld in new[:10]]
        if len(new) > 10:
            detail.append(f"... and {len(new) - 10} more")
        detail.append("`reg lint` blocks a commit on each of these.")
        return Finding(
            "budget", FAIL,
            f"{len(new)} prose field(s) over {limit} chars and not grandfathered",
            detail=detail,
            remedy="shorten the field (`reg compact` moves prose into the body), "
                   "or `reg lint --write-baseline --accept-new`",
        )
    if stale:
        detail = [f"{rid} {fld}" for rid, fld in stale[:10]]
        if len(stale) > 10:
            detail.append(f"... and {len(stale) - 10} more")
        return Finding(
            "budget", WARN,
            f"{len(stale)} baseline entry/entries are no longer over budget",
            detail=detail, remedy="reg lint --write-baseline",
        )
    if not limit:
        return Finding("budget", INFO,
                       f"field_budget is 0; the prose-budget ratchet is off "
                       f"({len(body_base)} body/bodies grandfathered under body_budget)")
    return Finding(
        "budget", OK,
        f"{len(base - body_base)} field(s) and {len(body_base)} body/bodies grandfathered, "
        f"baseline current, budget {limit}")


#: How many fallback-decided paths to name before summarising the rest.
LANGSET_PATHS_SHOWN = 10


def check_langset(store) -> Finding:
    """Does every named langset load, and what is the fallback deciding?

    TWO QUESTIONS, and the first is a `fail` because its symptom is silence: a
    langset name with no `.conf` loads zero rules, so `reg scan` walks those
    files, matches nothing and reports CLEAN. An advisory pass that reports zero
    because it scanned nothing is worse than one that reports nothing at all.

    The second is deliberately `info` with NO threshold. `langset:` answers
    exactly one question -- what a file with no extension and no recognisable
    shebang IS -- and on a repository with dotfiles and vendored trees it ends
    up deciding files that are not code at all, which is what `scan_exclude:`
    is for. Whether any given one is code is a judgement, so this NAMES them and
    stops. Inventing a threshold here would manufacture a finding, and a
    manufactured finding in an advisory report is what teaches people to ignore
    it.
    """
    root = store.root
    cfg = store.config

    names, missing = [], []
    for name in ([cfg.langset] + list(cfg.langset_ext.values()) + list(cfg.langset_comment)
                 + list(cfg.langset_file.values()) + list(cfg.langset_shebang.values())):
        if not name or name in names:
            continue
        names.append(name)
        rules, _errs = langset_mod.load_langset(name, root=root)
        if not rules:
            missing.append(name)
    if missing:
        return Finding(
            "langset", FAIL,
            f"no rules load for langset(s): {', '.join(missing)}",
            detail=["A named langset with no .conf scans nothing, silently: `reg scan`",
                    "walks those files, matches no rule, and reports clean."],
            remedy="add .reg/langsets/<name>.conf, or correct the name in .reg/config",
        )

    counts: dict[str, int] = {}
    fallback_paths: list[str] = []
    unscanned = 0
    excluded = 0
    for raw in anchors.iter_repo_files(root, cfg.skip_dirs, for_scan=True):
        rel = anchors.norm_rel(raw)
        if anchors.is_scan_excluded(rel, cfg.scan_exclude):
            # Counted, because the other two numbers invite subtraction and a
            # file that left the census before either of them is named nowhere:
            # on this repository 33 of 1254 files, a third of what the fallback
            # decides, absent from a census that otherwise looks complete.
            excluded += 1
            continue
        name = langset_mod.langset_for_path(rel, root, cfg.langset, cfg.languages)
        if not name:
            unscanned += 1
            continue
        counts[name] = counts.get(name, 0) + 1
        # Asked a SECOND time with no fallback: None now means the fallback --
        # and nothing else -- decided this file. Reached only for an
        # extensionless path, so the extra shebang read is bounded by those.
        if (not os.path.splitext(rel)[1]
                and langset_mod.langset_for_path(rel, root, None, cfg.languages) is None):
            fallback_paths.append(rel)

    census = ", ".join(f"{n}: {c}" for n, c in sorted(counts.items())) or "none"
    detail = [f"scannable by langset -- {census}",
              f"no langset, never scanned -- {unscanned} file(s)",
              f"outside the census entirely, by `scan_exclude:` -- {excluded} file(s)"]
    remedy = ""
    if fallback_paths:
        detail.append(f"decided ONLY by `langset: {cfg.langset}` "
                      f"(no extension, no shebang) -- {len(fallback_paths)} file(s):")
        detail += ["  " + p for p in fallback_paths[:LANGSET_PATHS_SHOWN]]
        if len(fallback_paths) > LANGSET_PATHS_SHOWN:
            detail.append(f"  ... and {len(fallback_paths) - LANGSET_PATHS_SHOWN} more")
        remedy = ("read that list: anything on it that is not code belongs in "
                  "`scan_exclude:` in .reg/config")
    return Finding(
        "langset", INFO,
        f"langset: {cfg.langset}; {sum(counts.values())} file(s) scannable, "
        f"{len(fallback_paths)} decided by the fallback",
        detail=detail, remedy=remedy,
    )


#: What reg-hook.sh appends reg's stderr to, beside the hook state.
HOOK_STDERR_LOG = "stderr.log"


def check_hook_state(state_dir, state_path, errors_log) -> Finding:
    """Is retrieval dedup working, and has the hook been failing in silence?

    THE ERRORS LOG IS THE POINT. `reg hook` runs inside an editing turn, where a
    non-zero exit or a line on stderr breaks the edit it exists to annotate --
    so it swallows every exception and writes the traceback to a file nobody
    looks at. A hook that has been crashing on every prompt for a week is
    indistinguishable, from the outside, from a registry with nothing to say.
    This is the one place that difference is visible, which is why it is `fail`.

    THREE CASES, not two, and only the middle one is a defect. NO `state_path`
    at all means the caller did not say where to look, so the honest answer is
    "cannot tell" -- `info`, the same way every other optional argument here
    degrades its check rather than removing it. A path that is ABSENT means the
    hook has not run here (`info`). A path that EXISTS but yielded no usable
    directory means it was refused for ownership or mode, and dedup is off
    without anything saying so (`warn`). Collapsing the first into the third
    would report a missing argument as a permissions fault.
    """
    if state_dir is None:
        if not state_path:
            return Finding(
                "hook-state", INFO,
                "hook state was not inspected; no state path was supplied",
                detail=["The caller passed neither the directory nor the path it would",
                        "occupy, so this check has nothing to read. It is not evidence",
                        "the hook is healthy, and not evidence it is not."],
            )
        if not os.path.exists(state_path):
            return Finding(
                "hook-state", INFO,
                f"no hook state directory at {state_path}; the hook has not run here",
                detail=["It is created on the first `reg hook` invocation. Nothing is",
                        "wrong -- but nothing has been retrieved through the hook in",
                        "this login session either."],
            )
        return Finding(
            "hook-state", WARN,
            "the hook state directory was refused; retrieval dedup is off",
            detail=[f"at {state_path}",
                    "It is refused outright when it is not owned by this user or is",
                    "group/world accessible: another user's file could otherwise",
                    "suppress a block this session never saw, and writing it would",
                    "leak which files are being edited.",
                    "The hook still works; it just re-prints every block on every edit.",
                    "The traceback log inside it was NOT checked: reading a file out of a",
                    "directory refused for its owner or mode is the thing that refusal",
                    "exists to prevent, so a crashing hook would show here as this warn",
                    "and not as the fail it is."],
            remedy="check owner and mode of that directory (must be 0700, and yours)",
        )

    # Two logs, two kinds of failure. errors.log holds what `reg hook` caught;
    # stderr.log, written by reg-hook.sh, holds what failed before reg.py could
    # catch anything: a REG_BIN that cannot be executed, an interpreter that is
    # gone, an import error. Reading only the first called those healthy.
    stderr_log = os.path.join(state_dir, HOOK_STDERR_LOG)
    for log, what in ((errors_log, "`reg hook` swallows every exception -- raising would "
                                   "break the edit it exists to annotate -- so this file "
                                   "is the only symptom."),
                      (stderr_log, "reg-hook.sh writes here what failed before `reg hook` "
                                   "could catch it: reg not executable, its interpreter "
                                   "gone, an import error.")):
        if not (log and os.path.isfile(log)):
            continue
        size, lines = 0, []
        try:
            size = os.path.getsize(log)
            with open(log, "r", encoding="utf-8", errors="replace") as fh:
                lines = [ln.rstrip("\n") for ln in fh if ln.strip()]
        except OSError:
            size, lines = 0, []
        if size:
            detail = [what]
            if lines:
                detail += ["last line:", "  " + lines[-1]]
            return Finding(
                "hook-state", FAIL,
                f"the retrieval hook has been failing silently "
                f"({size} bytes in {os.path.basename(log)})",
                detail=detail,
                remedy=f"read {log}, fix the cause, then remove the file",
            )

    skip = {os.path.basename(errors_log) if errors_log else None, HOOK_STDERR_LOG}
    try:
        entries = [n for n in os.listdir(state_dir) if n not in skip]
    except OSError:
        entries = []
    if not entries:
        return Finding("hook-state", OK,
                       "hook state directory present and empty; no session state held")
    oldest = None
    for name in entries:
        try:
            mtime = os.path.getmtime(os.path.join(state_dir, name))
        except OSError:
            continue
        oldest = mtime if oldest is None else min(oldest, mtime)
    age = ""
    if oldest is not None:
        age = f", oldest {(time.time() - oldest) / 86400.0:.1f} day(s) old"
    return Finding(
        "hook-state", INFO,
        f"{len(entries)} session state file(s){age}",
        detail=[f"in {state_dir}",
                "Under XDG_RUNTIME_DIR these go when the login session ends; anywhere",
                "else the hook prunes files a week old when a new session starts."],
    )


#: How many absent tool names to print before the count stands alone.
TOOLS_NAMES_SHOWN = 12


def check_tools(store) -> Finding:
    """Is the tool manifest readable, and what is missing on this machine?

    An absent tool, or one whose declared location is not here, is `info`,
    never a finding: the manifest is shared across machines. A location that
    names two environments is a `warn`, since the tool is here and reg will
    not choose (ADR-0496). Resolution reads the filesystem and never runs a
    subprocess, so doctor stays hermetic. `tools` is imported inside the
    function, and only once a manifest has been loaded (ADR-0270).
    """
    if store.config.tools_mode == "off":
        return Finding("tools", INFO,
                       "`tools: off` in .reg/config; the subsystem is not loaded")
    specs = list(store.tools)
    errors = list(store.tool_errors)
    # A leftover `pin` is a note carried under whatever the check finds, never
    # its own finding: returning on it would hide the absent-tools line for good.
    pinned = sorted(s.name for s in specs if s.location == "pin")
    pin_note = []
    if pinned:
        pin_note = [f"{len(pinned)} declared tool(s) say policy 'pin', which no longer has any effect;",
                    "column 2 of .reg/tools is now the location, where 'pin' means PATH as 'any' does",
                    "pinned: " + ", ".join(pinned[:TOOLS_NAMES_SHOWN])]
    if errors:
        return Finding(
            "tools", WARN,
            f"{len(errors)} line(s) of .reg/tools were not read",
            detail=errors[:TOOLS_NAMES_SHOWN] + pin_note,
            remedy="correct the line in .reg/tools (TAB-separated: name, location, "
                   "version_cmd, subcommands, version_re, help_cmd, note)",
        )
    if not specs:
        return Finding("tools", INFO,
                       "no .reg/tools; the tool subsystem is off by construction")
    from . import tools as tools_mod
    causes = {s.name: tools_mod.resolve(store.root, s)[1] for s in specs}
    by_spec = {s.name: s for s in specs}
    absent = sorted(n for n, c in causes.items() if c == "not-installed")
    moved = sorted(f"{n} ({c.partition(':')[2]})" for n, c in causes.items()
                   if c.startswith("location-missing:"))
    unresolved = sorted(f"{n}: {c}" for n, c in causes.items()
                        if c and c != "not-installed"
                        and not c.startswith("location-missing:"))
    # This machine's .reg/tools.local (TODO-0500). A file that cannot be read
    # is already in `unresolved`, once per tool, as location-unreadable.
    try:
        _, _, local_msgs = tools_mod.load_local_locations(store.root)
    except (OSError, UnicodeDecodeError):
        local_msgs = []
    local_msgs = [m for m in local_msgs if not any(m in u for u in unresolved)]
    overridden = sorted(f"{s.name} ({loc})" for s in specs
                        for loc, src in [tools_mod.effective_location(store.root, s)] if src)
    local_note = []
    if overridden:
        local_note = [f"located by {tools_mod.TOOLS_LOCAL_PATH} on this machine: "
                      + ", ".join(overridden[:TOOLS_NAMES_SHOWN])]
    detail = []
    for label, names in (("absent", absent), ("location missing", moved)):
        if names:
            detail.append(f"{label}: " + ", ".join(names[:TOOLS_NAMES_SHOWN]))
            if len(names) > TOOLS_NAMES_SHOWN:
                detail.append(f"        ... and {len(names) - TOOLS_NAMES_SHOWN} more")
    if unresolved or local_msgs:
        summary = (f"{len(unresolved)} declared tool(s) cannot be resolved here" if unresolved
                   else f"{len(local_msgs)} line(s) of {tools_mod.TOOLS_LOCAL_PATH} were not read")
        return Finding(
            "tools", WARN, summary,
            detail=(unresolved[:TOOLS_NAMES_SHOWN] + local_msgs[:TOOLS_NAMES_SHOWN]
                    + detail + local_note + pin_note),
            remedy="ambiguous-location: two environments share that name here; remove or "
                   "rename one, since reg will not pick between them. bad-location or "
                   f"location-unreadable from {tools_mod.TOOLS_LOCAL_PATH}: correct that file, "
                   "which is this machine's alone",
        )
    if absent or moved:
        detail = ["The manifest is shared across machines, so an absent tool is a skip",
                  "and never a defect. Capture its help on a machine that has it."] + detail
        return Finding(
            "tools", INFO,
            f"{len(absent) + len(moved)} of {len(specs)} declared tool(s) "
            f"are not on this machine",
            detail=detail + local_note + pin_note,
        )
    return Finding("tools", OK, f"all {len(specs)} declared tool(s) resolve",
                   detail=local_note + pin_note)


# ---------------------------------------------------------------------------
# gate -- is anything actually running `reg lint`? (TODO-0436)
# ---------------------------------------------------------------------------

def _git_dirs(root: str):
    """(worktree top, git dir, common git dir) for `root`, or None outside git.

    Read from the filesystem, never by running git: this module forks nothing.
    A `.git` FILE is a worktree or submodule pointer (`gitdir: <path>`), and a
    worktree's hooks and config live in the common dir its `commondir` names.
    """
    here = os.path.abspath(root)
    while True:
        dot = os.path.join(here, ".git")
        if os.path.isdir(dot):
            return here, dot, dot
        if os.path.isfile(dot):
            try:
                with open(dot, encoding="utf-8") as fh:
                    line = fh.readline().strip()
            except OSError:
                return None
            if not line.startswith("gitdir:"):
                return None
            gitdir = os.path.normpath(os.path.join(here, line[len("gitdir:"):].strip()))
            common = gitdir
            try:
                with open(os.path.join(gitdir, "commondir"), encoding="utf-8") as fh:
                    common = os.path.normpath(os.path.join(gitdir, fh.read().strip()))
            except OSError:
                pass
            return here, gitdir, common
        parent = os.path.dirname(here)
        if parent == here:
            return None
        here = parent


def _hooks_dir(top: str, common: str) -> str:
    """`core.hooksPath` from the repository config when set, else `hooks/`.

    Only the repository's own config is read; a hooksPath set globally is
    invisible here, and the finding says which directory it looked in so a
    reader in that situation can tell."""
    in_core = False
    try:
        with open(os.path.join(common, "config"), encoding="utf-8") as fh:
            for raw in fh:
                line = raw.strip()
                if line.startswith("["):
                    in_core = line.lower().replace(" ", "") == "[core]"
                    continue
                if in_core and "=" in line:
                    key, _, val = line.partition("=")
                    if key.strip().lower() == "hookspath":
                        path = os.path.expanduser(val.strip().strip('"'))
                        return path if os.path.isabs(path) else os.path.join(top, path)
    except OSError:
        pass
    return os.path.join(common, "hooks")


def _install_types(config_text: str) -> list:
    """`default_install_hook_types` from a .pre-commit-config.yaml, or the one
    stage `pre-commit install` installs without it. A line reader, not YAML:
    the key is top-level and its value a flow or block list of bare words."""
    lines = config_text.splitlines()
    for i, line in enumerate(lines):
        if not line.startswith("default_install_hook_types:"):
            continue
        rest = line.split(":", 1)[1].strip()
        if rest.startswith("["):
            return [w.strip().strip("'\"") for w in rest.strip("[]").split(",") if w.strip()]
        out = []
        for nxt in lines[i + 1:]:
            item = nxt.strip()
            if not item.startswith("- "):
                break
            out.append(item[2:].strip().strip("'\""))
        return out or ["pre-commit"]
    return ["pre-commit"]


def _mentions_lint(text: str) -> bool:
    return any(k in text for k in ("reg-lint", "reg lint", "pre-commit-reg-lint"))


def check_gate(store) -> Finding:
    """Does anything run `reg lint` as a gate, and is it actually installed?

    The case this exists for is CONFIGURED BUT NOT INSTALLED: a
    `.pre-commit-config.yaml` naming `reg-lint` in a clone where
    `pre-commit install` never ran. Every commit there runs zero checks and
    nothing says so -- this repository needed tests/hooks/check_hooks_active.sh
    for exactly that. That is `fail`: something silently not working.

    No gate at all is `info`, not `warn`. A repository may gate in a CI this
    cannot see, or choose not to gate, and a permanent warn on a deliberate
    choice is how a check teaches you to stop reading it.
    """
    dirs = _git_dirs(store.root)
    if dirs is None:
        return Finding("gate", INFO, "not in a git repository; there is no commit gate to check")
    top, _gitdir, common = dirs
    hooks = _hooks_dir(top, common)
    cfg_path = os.path.join(top, ".pre-commit-config.yaml")
    cfg_text = ""
    try:
        with open(cfg_path, encoding="utf-8") as fh:
            cfg_text = fh.read()
    except OSError:
        pass
    if cfg_text and _mentions_lint(cfg_text):
        stages = _install_types(cfg_text)
        missing = [st for st in stages
                   if not os.access(os.path.join(hooks, st), os.X_OK)]
        if missing:
            return Finding(
                "gate", FAIL,
                f"reg-lint is configured but git runs no hook for: {', '.join(missing)}",
                detail=[f"{os.path.relpath(cfg_path, store.root)} names reg-lint, and "
                        f"{hooks} has no executable {', '.join(missing)}.",
                        "Every such commit runs zero checks, and nothing else reports it."],
                remedy="pre-commit install --install-hooks",
            )
        return Finding("gate", OK,
                       f"reg-lint is configured and installed for: {', '.join(stages)}")
    for stage in ("pre-commit", "pre-push", "pre-merge-commit"):
        try:
            with open(os.path.join(hooks, stage), encoding="utf-8", errors="replace") as fh:
                if _mentions_lint(fh.read()):
                    return Finding("gate", OK, f"the {stage} git hook runs reg lint")
        except OSError:
            continue
    ci = []
    wf = os.path.join(top, ".github", "workflows")
    candidates = [os.path.join(top, ".gitlab-ci.yml")]
    try:
        candidates += [os.path.join(wf, n) for n in sorted(os.listdir(wf))
                       if n.endswith((".yml", ".yaml"))]
    except OSError:
        pass
    for path in candidates:
        try:
            with open(path, encoding="utf-8", errors="replace") as fh:
                if _mentions_lint(fh.read()):
                    ci.append(os.path.relpath(path, top))
        except OSError:
            continue
    if ci:
        return Finding("gate", OK, f"reg lint runs in CI ({', '.join(ci)}); no local hook",
                       detail=["Whether that CI job runs and is required is not visible here."])
    return Finding(
        "gate", INFO,
        "nothing runs reg lint as a gate here",
        detail=["No .pre-commit-config.yaml entry, git hook or CI workflow names it, so a",
                "broken anchor or a duplicate id reaches the history unannounced."],
        remedy="reg init --pre-commit",
    )


# ---------------------------------------------------------------------------
# claude-hook -- is the retrieval hook wired to a reg that exists? (TODO-0436)
# ---------------------------------------------------------------------------

# The hook's settings entry carries its CLI as `env REG_BIN=<path> bash ...`.
_REG_BIN_RE = re.compile(r"(?<![A-Za-z0-9])(REG_BIN)=(\S+)")


def _hook_entries(settings_path: str) -> list:
    """`(event, group index, handler index, command)` for every hook command in
    a Claude Code settings file or a Codex hooks.json, which share the shape."""
    import json
    try:
        with open(settings_path, encoding="utf-8") as fh:
            data = json.load(fh)
    except (OSError, ValueError):
        return []
    hooks = data.get("hooks") if isinstance(data, dict) else None
    out = []
    for event, groups in (hooks if isinstance(hooks, dict) else {}).items():
        for g, group in enumerate(groups if isinstance(groups, list) else []):
            handlers = group.get("hooks") if isinstance(group, dict) else None
            for h, hook in enumerate(handlers if isinstance(handlers, list) else []):
                cmd = hook.get("command") if isinstance(hook, dict) else None
                if isinstance(cmd, str):
                    out.append((event, g, h, cmd))
    return out


def _is_reg_hook(cmd: str) -> bool:
    return "reg-hook" in cmd or bool(re.search(r"\breg(\.py)?\b.*\bhook\b", cmd))


def _gone_reg_bin(cmd: str) -> str:
    """`REG_BIN=<path>` as written, when the command names a reg that is not
    there, or one that cannot run: reg-hook.sh runs a non-`.py` REG_BIN itself,
    so a console script without its execute bit is as silent as a missing one."""
    m = _REG_BIN_RE.search(cmd)
    if not m:
        return ""
    path = os.path.expanduser(m.group(2).strip("'\""))
    if not os.path.isfile(path):
        return f"{m.group(1)}={m.group(2)}"
    if not path.endswith(".py") and not os.access(path, os.X_OK):
        return f"{m.group(1)}={m.group(2)} (not executable)"
    return ""


def _gone_hook_script(cmd: str) -> str:
    """The reg-hook.sh a command runs, when it is not there: hand-wiring names it
    by absolute path (docs/reference.md), and a moved checkout leaves bash
    exiting 127 on every edit."""
    script = _hook_script(cmd)
    if script is None:
        return "the command cannot be split as a shell would"
    if script and not os.path.isfile(os.path.expanduser(script)):
        return f"{script} is not there"
    return ""


#: The plugin's name in .claude-plugin/plugin.json; enabledPlugins keys it as
#: `<name>@<marketplace>`, and the marketplace part is whatever the user added.
PLUGIN_NAME = "chesterton"


def _enables_plugin(settings_path: str) -> bool:
    """Does this settings file turn the chesterton plugin on? Claude Code keeps
    an installed plugin's state in enabledPlugins, not in the hooks block."""
    import json
    try:
        with open(settings_path, encoding="utf-8") as fh:
            data = json.load(fh)
    except (OSError, ValueError):
        return False
    enabled = data.get("enabledPlugins") if isinstance(data, dict) else None
    return isinstance(enabled, dict) and any(
        value is True and isinstance(key, str) and key.split("@", 1)[0] == PLUGIN_NAME
        for key, value in enabled.items())


def check_claude_hook(store) -> Finding:
    """Is the Claude Code retrieval hook wired, and to a reg that is there?

    The hook exits 0 when it cannot find its CLI -- it must never break the
    edit it annotates -- so a hook pointing at a deleted reg reads, from the
    session, exactly like a file no record governs. That is `warn`. Not wired
    at all is `info`: the hook is optional, and other agents never have one.
    Reads `$CLAUDE_CONFIG_DIR` (default `~/.claude`) and the repository's own
    `.claude/`; settings files only, nothing is run.
    """
    user_dir = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")
    dirs = _git_dirs(store.root)
    top = dirs[0] if dirs else store.root
    files = [os.path.join(user_dir, "settings.json"),
             os.path.join(top, ".claude", "settings.json"),
             os.path.join(top, ".claude", "settings.local.json")]
    wired = [(path, cmd) for path in files
             for _, _, _, cmd in _hook_entries(path) if _is_reg_hook(cmd)]
    plugin = [path for path in files if _enables_plugin(path)]
    if plugin and wired:
        return Finding(
            "claude-hook", WARN,
            "both the chesterton plugin and a settings hook deliver the records",
            detail=[f"plugin enabled in {plugin[0]}", f"hook in {wired[0][0]}",
                    "Both run on every edit, so each record arrives twice and spends the budget twice."],
            remedy="keep one: `/plugin uninstall chesterton`, or remove reg's entries from that settings file",
        )
    if plugin and not wired:
        # Its hook runs the reg.py the plugin ships (ADR-0523), so there is no
        # REG_BIN here to check: the plugin cache holds both halves.
        return Finding("claude-hook", OK,
                       f"the chesterton plugin delivers the records ({plugin[0]})")
    if not wired:
        return Finding("claude-hook", INFO, "no Claude Code hook calls reg on this machine",
                       detail=["Records reach a Claude session only if it runs `reg query`."])
    gone = [f"{path}: {_gone_reg_bin(cmd)}" for path, cmd in wired if _gone_reg_bin(cmd)]
    if gone:
        return Finding(
            "claude-hook", WARN,
            "the Claude Code hook names a reg that is not there, so it has been silent",
            detail=gone + ["The hook exits 0 without its CLI, which reads as 'no records apply'."],
            remedy="correct REG_BIN in that settings file",
        )
    lost = [f"{path}: {_gone_hook_script(cmd)}" for path, cmd in wired if _gone_hook_script(cmd)]
    if lost:
        return Finding(
            "claude-hook", WARN,
            "the Claude Code hook runs a reg-hook.sh that is not there",
            detail=lost + ["Every edit then runs a command that fails, and no record is delivered."],
            remedy="run `reg setup claude`, or correct the path in that settings file",
        )
    return Finding("claude-hook", OK,
                   f"the Claude Code hook is wired ({os.path.basename(wired[0][0])})")


# ---------------------------------------------------------------------------
# claude-links -- do the links `reg setup claude` made still resolve? (TODO-0493)
# ---------------------------------------------------------------------------

def check_claude_links(store) -> Finding:
    """The hook script and skills `reg setup claude` links, under Claude's dir.

    A link whose target is gone -- reg uninstalled, a clone moved -- fails
    every hook run (bash cannot open the script) or drops the skill, and the
    claude-hook check cannot see it: it reads REG_BIN, not the script. Only
    LINKS are judged. A real file or directory in one of these places belongs
    to whoever put it there (ADR-0491), and its contents are not this check's
    business. `store` is unused; the signature matches the other checks.
    """
    from . import setup as setup_mod
    cfg = setup_mod.config_dir()
    present, gone = 0, []
    for _, rel in setup_mod.LINKS:
        path = os.path.join(cfg, rel)
        if not os.path.lexists(path):
            continue
        present += 1
        if os.path.islink(path) and not os.path.exists(path):
            gone.append(f"{path} -> {os.readlink(path)}")
    if not present:
        return Finding("claude-links", INFO,
                       f"no reg hook script or skill under {cfg}",
                       detail=["`reg setup claude` installs both."])
    if gone:
        return Finding(
            "claude-links", WARN,
            f"{len(gone)} link(s) under {cfg} point at something that is gone",
            detail=gone + ["A dangling reg-hook.sh fails every hook run; a dangling "
                           "skill is simply missing."],
            remedy="reg setup claude (re-points links reg made), or remove them",
        )
    return Finding("claude-links", OK, f"the hook script and skills under {cfg} resolve")


# ---------------------------------------------------------------------------
# agy-hook -- is reg's Antigravity CLI hook wired, switched on, and to a reg
# that is there? (ADR-0564)
# ---------------------------------------------------------------------------

def _agy_hook_entries(path: str):
    """`(hook name, enabled, event, command)` for every handler in an agy
    hooks.json, whose top-level keys are hook names: [] when there is no file,
    None when there is one that cannot be read as JSON -- agy cannot read it
    either, so no hook in it runs, reg's included."""
    import json
    if not os.path.lexists(path):
        return []
    try:
        with open(path, encoding="utf-8") as fh:
            data = json.load(fh)
    except (OSError, ValueError):
        return None  # reported as unreadable, never as "no hook"  @reg 0564
    out = []
    for name, spec in (data.items() if isinstance(data, dict) else ()):
        if not isinstance(spec, dict):
            continue
        enabled = spec.get("enabled", True) is not False
        for event, entries in spec.items():
            if not isinstance(entries, list):
                continue
            for entry in entries:
                if not isinstance(entry, dict):
                    continue
                handlers = entry.get("hooks") if "hooks" in entry else [entry]
                for h in handlers if isinstance(handlers, list) else ():
                    cmd = h.get("command") if isinstance(h, dict) else None
                    if isinstance(cmd, str):
                        out.append((name, enabled, event, cmd))
    return out


def check_agy_hook(store) -> Finding:
    """Is reg's agy hook wired for both of its events, switched on, and to a reg
    and a hook script that are there?

    agy fails a hook open and says nothing in the session, so each of these
    reads, from inside agy, exactly as "no record applies". Both events are
    needed: PostToolUse only queues an edit, and PreInvocation is what delivers
    it. Reads `~/.gemini/config/hooks.json` and the repository's own
    `.agents/hooks.json`; files only, nothing is run.
    """
    from . import setup as setup_mod
    dirs = _git_dirs(store.root)
    top = dirs[0] if dirs else store.root
    files = [os.path.join(setup_mod.agy_config_dir(), "hooks.json"),
             os.path.join(os.path.abspath(top), ".agents", "hooks.json")]
    entries = {path: _agy_hook_entries(path) for path in files}
    unreadable = [path for path, found in entries.items() if found is None]
    if unreadable:
        return Finding(
            "agy-hook", WARN,
            f"agy's hooks.json cannot be read, so agy runs none of its hooks: {unreadable[0]}",
            detail=unreadable[1:] + ["agy fails it open without a word, reg's hook included."],
            remedy="fix the JSON by hand, then run reg setup agy",
        )
    wired = [(path, name, on, event, cmd) for path, found in entries.items()
             for name, on, event, cmd in found if _is_reg_hook(cmd)]
    if not wired:
        return Finding("agy-hook", INFO, "no agy hook calls reg on this machine",
                       detail=["`reg setup agy` wires it."])
    broken = []
    for path, _, _, _, cmd in wired:
        if _gone_reg_bin(cmd):
            broken.append(f"{path}: {_gone_reg_bin(cmd)}")
        script = _hook_script(cmd)
        if script is None:
            broken.append(f"{path}: the command cannot be split as a shell would: {cmd}")
        elif script and not os.path.isfile(
                os.path.join(os.path.dirname(path), os.path.expanduser(script))):
            broken.append(f"{path}: the hook script {script} is not there")
    if broken:
        return Finding(
            "agy-hook", WARN,
            "the agy hook names a reg or a hook script that is not there, so it has been silent",
            detail=sorted(set(broken)),
            remedy="reg setup agy (or --config-dir for a repository's .agents/)",
        )
    off = sorted({f"{path}: hook \"{name}\"" for path, name, on, _, _ in wired if not on})
    if off:
        return Finding(
            "agy-hook", WARN,
            "reg's agy hook is switched off (\"enabled\": false)",
            detail=off + ["agy skips a disabled hook without a word."],
            remedy="remove \"enabled\": false from that hook, or delete the hook",
        )
    events = {event for _, _, _, event, _ in wired}
    missing = [e for e in ("PreInvocation", "PostToolUse") if e not in events]
    if missing:
        return Finding(
            "agy-hook", WARN,
            f"the agy hook has no {' or '.join(missing)} entry, so edits are not answered",
            detail=["PostToolUse queues an edited file and PreInvocation delivers its "
                    "records; either alone delivers none of an edit's."],
            remedy="reg setup agy",
        )
    named = sorted({p for p, *_ in wired})
    return Finding("agy-hook", OK, f"the agy hook is wired ({', '.join(named)})")


# ---------------------------------------------------------------------------
# hermes-plugin -- is reg's Hermes plugin linked, and enabled in Hermes? (ADR-0565)
# ---------------------------------------------------------------------------

def _yaml_list(value: str, following: list, indent: int) -> list:
    """A YAML list given inline (`[a, b]`) or as `- item` lines indented past
    `indent`; the two shapes Hermes writes."""
    value = value.split("#", 1)[0].strip()
    if value.startswith("[") and value.endswith("]"):
        return [v.strip().strip("'\"") for v in value[1:-1].split(",") if v.strip()]
    items = []
    for line in following:
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if len(line) - len(line.lstrip()) <= indent or not stripped.startswith("- "):
            break
        items.append(stripped[2:].split("#", 1)[0].strip().strip("'\""))
    return items


def _hermes_plugin_lists(config_path: str):
    """`(enabled, disabled)` from config.yaml's `plugins:` block: ([], []) when
    there is no file, None when it cannot be read. Line-based, not a YAML
    parser: the floor is Python 3.10 with no YAML library, and these are two
    plain lists Hermes writes itself."""
    if not os.path.lexists(config_path):
        return [], []
    try:
        with open(config_path, encoding="utf-8") as fh:
            lines = fh.read().splitlines()
    except (OSError, UnicodeDecodeError):
        return None  # reported as unknown, never as "not enabled"  @reg 0565
    lists = {"enabled": [], "disabled": []}
    in_plugins, child = False, None
    for i, line in enumerate(lines):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        indent = len(line) - len(line.lstrip())
        if indent == 0:
            in_plugins = stripped.split("#", 1)[0].strip() == "plugins:"
            child = None
            continue
        if not in_plugins:
            continue
        if child is None:
            child = indent
        key, sep, value = stripped.partition(":")
        if indent == child and sep and key in lists:
            lists[key] = _yaml_list(value, lines[i + 1:], indent)
    return lists["enabled"], lists["disabled"]


def check_hermes_plugin(store) -> Finding:
    """Is reg's Hermes plugin linked under Hermes's home, and enabled there?

    Hermes loads a plugin only when `plugins.enabled` names it and
    `plugins.disabled` does not, and skips one it does not load without a word
    in the session. A link whose target is gone is the same silence. Reads
    `$HERMES_HOME` (default `~/.hermes`); files only, nothing is run. `store`
    is unused; the signature matches the other checks.
    """
    from . import setup as setup_mod
    home = setup_mod.hermes_home()
    dest = os.path.join(home, setup_mod.HERMES_PLUGIN[1])
    name = os.path.basename(dest)
    if not os.path.lexists(dest):
        return Finding("hermes-plugin", INFO, f"reg's Hermes plugin is not in {os.path.dirname(dest)}",
                       detail=["`reg setup hermes` links it."])
    if not os.path.exists(dest):
        return Finding(
            "hermes-plugin", WARN,
            f"{dest} links to something that is gone, so Hermes loads no plugin there",
            detail=[f"{dest} -> {os.readlink(dest)}"],
            remedy="reg setup hermes (re-points a link reg made)",
        )
    config = os.path.join(home, "config.yaml")
    lists = _hermes_plugin_lists(config)
    if lists is None:
        return Finding(
            "hermes-plugin", WARN,
            f"reg's Hermes plugin is linked, but {config} cannot be read, so reg cannot "
            f"tell whether Hermes loads it",
            remedy="make config.yaml readable, then run reg doctor again",
        )
    enabled, disabled = lists
    if name in disabled:
        return Finding(
            "hermes-plugin", WARN,
            f"reg's Hermes plugin is disabled (plugins.disabled names {name})",
            detail=["A name in plugins.disabled wins over plugins.enabled."],
            remedy=f"hermes plugins enable {name}",
        )
    if name not in enabled:
        return Finding(
            "hermes-plugin", WARN,
            "reg's Hermes plugin is linked but not enabled, so Hermes does not load it",
            detail=["Hermes loads only the plugins plugins.enabled names."],
            remedy=f"hermes plugins enable {name}",
        )
    return Finding("hermes-plugin", OK, f"reg's Hermes plugin is linked and enabled ({dest})")


# ---------------------------------------------------------------------------
# pi-extension -- is reg's pi extension linked, to something that is there? (ADR-0566)
# ---------------------------------------------------------------------------

def check_pi_extension(store) -> Finding:
    """Is reg's pi extension linked under pi's agent dir, and does the link resolve?

    pi loads every extension it finds there, so the link is the whole wiring;
    one whose target is gone loads nothing, without a word in the session.
    Reads `$PI_CODING_AGENT_DIR` (default `~/.pi/agent`); files only. `store`
    is unused; the signature matches the other checks.
    """
    from . import setup as setup_mod
    dest = os.path.join(setup_mod.pi_agent_dir(), setup_mod.PI_EXTENSION[1])
    if not os.path.lexists(dest):
        return Finding("pi-extension", INFO, f"reg's pi extension is not in {os.path.dirname(dest)}",
                       detail=["`reg setup pi` links it."])
    if not os.path.exists(os.path.join(dest, "index.ts")):
        return Finding(
            "pi-extension", WARN,
            f"{dest} holds no index.ts (a link to something gone?), so pi loads nothing there",
            detail=[f"{dest} -> {os.readlink(dest)}"] if os.path.islink(dest) else [],
            remedy="reg setup pi (re-points a link reg made)",
        )
    return Finding("pi-extension", OK, f"reg's pi extension is linked ({dest})")


# ---------------------------------------------------------------------------
# minimax-hook -- is reg's MiniMax Code hook wired, switched on, and to a reg
# that is there? (ADR-0567)
# ---------------------------------------------------------------------------

def check_minimax_hook(store) -> Finding:
    """Is reg's hook in MiniMax Code's hooks.json, switched on, and to a reg and
    a hook script that are there?

    MiniMax Code runs the hooks of its user hooks.json only when the file says
    `"enabled": true`, and a missing key means off; it says nothing about a hook
    it skips. Reads `$MINIMAX_DATA_DIR/hooks.json` (default `~/.minimax`); files
    only, nothing is run. `store` is unused; the signature matches the others.
    """
    import json
    from . import setup as setup_mod
    path = os.path.join(setup_mod.minimax_data_dir(), "hooks.json")
    wired = [cmd for _, _, _, cmd in _hook_entries(path) if _is_reg_hook(cmd)]
    if not wired:
        return Finding("minimax-hook", INFO, "no MiniMax Code hook calls reg on this machine",
                       detail=["`reg setup minimax` wires it."])
    broken = sorted({f"{path}: {why}" for cmd in wired
                     for why in (_gone_reg_bin(cmd), _gone_hook_script(cmd)) if why})
    if broken:
        return Finding(
            "minimax-hook", WARN,
            "the MiniMax Code hook names a reg or a hook script that is not there, so it has been silent",
            detail=broken, remedy="reg setup minimax",
        )
    try:
        with open(path, encoding="utf-8") as fh:
            enabled = json.load(fh).get("enabled")
    except (OSError, ValueError, AttributeError):
        enabled = None  # _hook_entries read it a moment ago; reported as not on  @reg 0567
    if enabled is not True:
        state = 'switched off ("enabled": false)' if enabled is False else 'not switched on (no "enabled": true)'
        return Finding(
            "minimax-hook", WARN,
            f"MiniMax Code's hooks.json is {state}, so it runs none of its hooks, reg's included",
            detail=[path],
            remedy='set "enabled": true at the top of that file',
        )
    return Finding("minimax-hook", OK, f"the MiniMax Code hook is wired and switched on ({path})")


# ---------------------------------------------------------------------------
# codex-hook -- is reg's Codex hook wired, its script there, and approved? (ADR-0504)
# ---------------------------------------------------------------------------

# One `[hooks.state."<key>"]` table header in Codex's config.toml, as Codex
# writes it: a basic or a literal string key.
_CODEX_STATE_RE = re.compile(
    r"""^\s*\[\s*hooks\s*\.\s*state\s*\.\s*("(?:[^"\\]|\\.)*"|'[^']*')\s*\]\s*(?:\#.*)?$""")
_CODEX_KEY_RE = re.compile(r"^\s*(trusted_hash|enabled)\s*=\s*(\S.*?)\s*(?:#.*)?$")


def _codex_hook_states(config_path: str):
    """`{key: {"trusted": bool, "enabled": bool}}` from config.toml's
    `[hooks.state."<key>"]` tables: {} when the file is absent, None when it is
    there and cannot be read.

    Line-based, not a TOML parser: the floor is Python 3.10, which has none, and
    these tables are Codex's own, written by /hooks with two scalar keys.
    """
    import json
    if not os.path.lexists(config_path):
        return {}
    try:
        with open(config_path, encoding="utf-8") as fh:
            lines = fh.read().splitlines()
    except (OSError, UnicodeDecodeError):
        return None  # unknown, reported as such, never as "nothing approved"  @reg 0505
    states, current = {}, None
    for line in lines:
        m = _CODEX_STATE_RE.match(line)
        if m:
            raw = m.group(1)
            try:
                key = json.loads(raw) if raw.startswith('"') else raw[1:-1]
            except ValueError:
                key = raw[1:-1]
            current = states.setdefault(key, {"trusted": False, "enabled": True})
            continue
        if line.lstrip().startswith("["):
            current = None
            continue
        m = _CODEX_KEY_RE.match(line)
        if current is not None and m:
            if m.group(1) == "trusted_hash":
                current["trusted"] = m.group(2) not in ('""', "''")
            else:
                current["enabled"] = m.group(2) != "false"
    return states


def _snake(event: str) -> str:
    """PostToolUse -> post_tool_use: Codex's spelling of an event in a trust key."""
    return re.sub(r"(?<!^)(?=[A-Z])", "_", event).lower()


def _hook_script(cmd: str):
    """The reg-hook.sh path a hook command runs, "" when it names none, or None
    when no shell could split it -- a command Codex cannot run either."""
    import shlex
    try:
        words = shlex.split(cmd)
    except ValueError:
        return None  # the caller reports it as broken  @reg 0505
    return next((w for w in words if w.endswith("reg-hook.sh")), "")


def check_codex_hook(store) -> Finding:
    """Is reg's Codex hook wired, its script there, and approved in Codex?

    Three ways it goes silent, and Codex says nothing about any of them in a
    non-interactive run: REG_BIN names a reg that is gone, the reg-hook.sh it
    runs is gone, or the entry was never approved in /hooks. Codex keeps an
    approval in config.toml, keyed by the entry's position --
    `[hooks.state."<hooks.json>:<event>:<group>:<handler>"]` -- with the hash
    of the entry it approved. reg reads that the approval exists, not that its
    hash still matches: the hash is over Codex's own serialisation of the
    entry, so an entry edited since reads as approved here and as modified in
    /hooks. Reads `$CODEX_HOME` (default `~/.codex`) and the repository's own
    `.codex/`; files only, nothing is run.
    """
    from . import setup as setup_mod
    cfg = os.path.abspath(setup_mod.codex_config_dir())
    dirs = _git_dirs(store.root)
    top = dirs[0] if dirs else store.root
    files = [os.path.join(cfg, "hooks.json"),
             os.path.join(os.path.abspath(top), ".codex", "hooks.json")]
    wired = [(path, event, g, h, cmd) for path in files
             for event, g, h, cmd in _hook_entries(path) if _is_reg_hook(cmd)]
    if not wired:
        return Finding("codex-hook", INFO, "no Codex hook calls reg on this machine",
                       detail=["`reg setup codex` wires it."])
    named = sorted({p for p, *_ in wired})
    broken = []
    for path, _, _, _, cmd in wired:
        if _gone_reg_bin(cmd):
            broken.append(f"{path}: {_gone_reg_bin(cmd)}")
        script = _hook_script(cmd)
        if script is None:
            broken.append(f"{path}: the command cannot be split as a shell would (a quote "
                          f"left open?): {cmd}")
        elif script and not os.path.exists(os.path.expanduser(script)):
            broken.append(f"{path}: the hook script {script} is not there")
    if broken:
        return Finding(
            "codex-hook", WARN,
            "the Codex hook names a reg or a hook script that is not there, so it has been silent",
            detail=sorted(set(broken)),
            remedy="reg setup codex (or --config-dir for a repository's .codex/)",
        )
    config = os.path.join(cfg, "config.toml")
    states = _codex_hook_states(config)
    if states is None:
        return Finding(
            "codex-hook", WARN,
            f"the Codex hook is wired, but {config} cannot be read, so reg cannot tell "
            f"whether Codex approved it",
            detail=["Codex skips a hook nobody approved, without a word."],
            remedy="make config.toml readable, then run reg doctor again",
        )
    unapproved, off = [], []
    for path, event, g, h, _ in wired:
        keys = {f"{p}:{_snake(event)}:{g}:{h}" for p in (path, os.path.realpath(path))}
        state = next((states[k] for k in keys if k in states), None)
        where = f"{path}: {event}, group {g}"
        if state is None or not state["trusted"]:
            unapproved.append(where)
        elif not state["enabled"]:
            off.append(where)
    if unapproved:
        return Finding(
            "codex-hook", WARN,
            f"Codex skips {len(unapproved)} of reg's {len(wired)} hook entries: "
            f"nobody approved them in /hooks",
            detail=unapproved,
            remedy="start codex, open /hooks, and approve the reg entries",
        )
    if off:
        return Finding(
            "codex-hook", WARN,
            f"{len(off)} of reg's Codex hook entries are switched off in /hooks",
            detail=off,
            remedy="start codex, open /hooks, and switch them back on",
        )
    return Finding("codex-hook", OK,
                   f"the Codex hook is wired and approved ({', '.join(named)})",
                   detail=["An entry edited after its approval shows as modified in /hooks, "
                           "which reg cannot see."])


# ---------------------------------------------------------------------------
# legacy-docs -- facts kept beside the registry instead of in it (TODO-0495)
# ---------------------------------------------------------------------------

#: The pre-registry homes the reg-curate-docs skill names, matched without
#: regard to case, at the root and in docs/.
LEGACY_DOCS = ("ASSUMPTIONS-AND-FALLBACKS.md", "ASSUMPTIONS.md", "FALLBACKS.md",
               "BACKLOG.md", "TODO.md", "TODOS.md", "NEXT.md", "ROADMAP.md",
               "DECISIONS.md", "NOTES.md", "SCRATCH.md", "HANDOFF.md")
#: Where ADR tools put their files: `docs/adr` (adr-tools, grill-with-docs'
#: domain-modeling), `docs/decisions` (MADR).
ADR_DIR_NAMES = ("adr", "adrs", "decisions")
_ADR_FILE_RE = re.compile(r"^\d{3,}-.+\.md$")


def check_legacy_docs(store) -> Finding:
    """Files holding facts the registry owns, outside it.

    Two kinds, and they differ in severity. An ADR file in the form ADR tools
    write (`docs/adr/0001-slug.md`), in a directory reg does not read as
    records, is drift one `reg import <dir>` clears: `warn`. That is the only
    place such a file is ever named -- one outside `adr_dir` is invisible to
    lint, and grill-with-docs keeps writing them after a migration. A BACKLOG.md
    or NOTES.md is `info`: reg-curate-docs allows one document of deferred work
    with no code to anchor to, and a permanent rc=1 on a correct repository is
    what ADR-0335 rules out. Folding either in is judgement, so this only names
    them.
    """
    root = store.root
    wanted = {n.lower() for n in LEGACY_DOCS}
    docs = []
    for sub in ("", "docs"):
        try:
            names = sorted(os.listdir(os.path.join(root, sub)))
        except OSError:
            continue
        docs += [os.path.join(sub, n) for n in names
                 if n.lower() in wanted and os.path.isfile(os.path.join(root, sub, n))]
    adr_dirs: dict[str, int] = {}
    for raw in anchors.iter_repo_files(root, store.config.skip_dirs, for_scan=False):
        rel = anchors.norm_rel(raw)
        parent, name = os.path.split(rel)
        if os.path.basename(parent) in ADR_DIR_NAMES and _ADR_FILE_RE.match(name):
            adr_dirs[parent] = adr_dirs.get(parent, 0) + 1
    detail = [f"{d}/: {n} ADR file(s) reg does not read -- `reg import {d}`"
              for d, n in sorted(adr_dirs.items())]
    if docs:
        detail += [f"{d}: a pre-registry document" for d in docs]
        detail.append("Use the reg-curate-docs skill to harvest each durable fact into a "
                      "record, then delete the file. A BACKLOG.md holding only work with "
                      "no code to anchor to may stay.")
    if adr_dirs:
        first = sorted(adr_dirs)[0]
        return Finding(
            "legacy-docs", WARN,
            f"{sum(adr_dirs.values())} ADR file(s) outside the registry"
            + (f", and {len(docs)} pre-registry document(s)" if docs else ""),
            detail=detail,
            remedy=f"reg import {first} --remove-source (anchor and falsify each, then "
                   "remove `imported:`)",
        )
    if docs:
        return Finding("legacy-docs", INFO,
                       f"{len(docs)} pre-registry document(s) beside the registry",
                       detail=detail)
    return Finding("legacy-docs", OK, "no pre-registry document or ADR file outside the registry")


def run(store, *, state_dir=None, state_path=None, errors_log=None,
        render_diff=None) -> list:
    """Every check, in a fixed order. One Finding each, always.

    `state_dir` is the hook's dedup directory when it is usable, else None;
    `state_path` is where it would be, whether or not it is there;
    `errors_log` is the hook's traceback log inside it; `render_diff(targets)
    -> render.Diff` compares the rendered rules files. Each is optional so this
    runs against a fixture, and a missing one degrades a single check to `info`
    rather than removing it from the report.
    """
    return [
        check_config(store),
        check_schema(store),
        check_render(store, render_diff),
        check_verify(store),
        check_budget(store),
        check_langset(store),
        check_hook_state(state_dir, state_path, errors_log),
        check_tools(store),
        check_gate(store),
        check_claude_hook(store),
        check_claude_links(store),
        check_codex_hook(store),
        check_agy_hook(store),
        check_hermes_plugin(store),
        check_pi_extension(store),
        check_minimax_hook(store),
        check_legacy_docs(store),
    ]
