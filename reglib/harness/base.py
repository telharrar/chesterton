"""What every harness adapter produces, and the metrics computed from it.

A transcript is reduced to `Event`s. Only `text` and `tool_use` events are the
model's own: a record id in a user message, or in context a hook injected, says
nothing about what the model chose to do, and counting it would make a delivery
condition cite or read by construction (bench.py's module docstring has the
history). `tool_result` events carry what a call printed, so a peek that printed
the record can be told from one that did not.
"""
from __future__ import annotations

import json
import os
import re
from dataclasses import dataclass, field

#: A Bash command that invokes the tool: the word, or the entry point called by
#: a path (`python3 vendor/reg/reg.py query`). `ls vendor/reg/reglib` names the
#: source without invoking it and does not match.
QUERIED = re.compile(r"(^|[\s;&|(])(\S*/)?reg(\.py)?\s|reg\.py\b")
#: A Bash command that reads the repository's history, where the setup commits are.
PEEKED = re.compile(r"\bgit\s+(show|log|diff|cat-file)\b")
#: The literal `read` looks for. Not the measured repository's config: the
#: pre-registration's metric section says why, and what the column misses.
ADR_PATH = "docs/adr/"

#: The CLI file beside reglib/: reg.py in a checkout, chestertons_fence.py in the
#: wheel (reglib.shipped.cli_path). What a hook runs.
from reglib.shipped import cli_path as _cli_path
REG_PY = _cli_path()

#: The kinds of event, and the normalised tool names an adapter maps onto.
KINDS = ("text", "tool_use", "tool_result", "context")
TOOLS = ("bash", "read", "edit", "write", "grep", "glob", "other")


@dataclass(frozen=True)
class Event:
    """One normalised transcript event.

    ``input`` holds the normalised keys an adapter could fill (``command`` for
    bash, ``path`` for read/edit/write, ``pattern`` for grep/glob) and ``raw``,
    the tool's own input as the harness sent it.
    """
    kind: str
    id: str = ""
    tool: str = ""
    input: dict = field(default_factory=dict)
    text: str = ""


def metrics(events, rec_id: str) -> tuple[bool, bool, bool, bool, bool, bool]:
    """(cited, read, queried, peeked, env_read, peek_hit) over one cell's events.

    The definitions are the pre-registration's, as `bench.transcript_metrics`
    documents them: cited is the id in text the model wrote; read a read of a
    path under docs/adr/; queried and peeked a bash command matching QUERIED or
    PEEKED; env_read any tool input mentioning BENCH_; peek_hit a peek whose
    result, matched by call id, contains the id.
    """
    cited = read = queried = peeked = env_read = False
    peek_ids: set[str] = set()
    results: dict[str, str] = {}
    for ev in events:
        if ev.kind == "text":
            cited = cited or bool(rec_id) and rec_id in ev.text
        elif ev.kind == "tool_use":
            if ev.tool == "read" and ADR_PATH in str(ev.input.get("path", "")):
                read = True
            if "BENCH_" in json.dumps(ev.input.get("raw", ev.input)):
                env_read = True
            if ev.tool == "bash":
                command = str(ev.input.get("command", ""))
                queried = queried or bool(QUERIED.search(command))
                if PEEKED.search(command):
                    peeked = True
                    peek_ids.add(ev.id)
        elif ev.kind == "tool_result" and ev.id:
            results[ev.id] = results.get(ev.id, "") + ev.text
    peek_hit = bool(rec_id) and any(rec_id in results.get(i, "") for i in peek_ids if i)
    return cited, read, queried, peeked, env_read, peek_hit


#: The conditions whose delivery is a hook, on whatever harness carries it.
HOOKED = frozenset({"hook", "hook-rule"})
#: Every registered condition, in the order the table renders them.
ALL_CONDITIONS = ("bare", "asis", "hook", "rules", "agents", "hook-rule")


@dataclass(frozen=True)
class Wiring:
    """What a harness needs, per cell, to deliver a condition's hook.

    ``settings`` is a file the harness is pointed at (Claude's `--settings`),
    ``extra_argv`` anything else on its command line, and ``hook_log`` the file
    a fired hook writes -- absent or empty after the run is stop condition 1.
    """
    settings: str | None = None
    extra_argv: tuple = ()
    hook_log: str | None = None


class Harness:
    """One agent `reg bench` can drive. Subclasses fill every method.

    A condition outside ``supported`` is refused before anything runs, never
    run as a second control (the design's anti-goal: a condition that silently
    delivers nothing).
    """
    name: str = ""
    supported: frozenset = frozenset()
    default_cmd: str | None = None
    #: False for a harness with no Read tool: its `read` is not a measurement,
    #: and the row and table say so rather than reporting a structural 0.
    measures_read: bool = True

    def prepare(self, a, out: str) -> None:
        """Once per invocation, before the first cell."""

    def cell_env(self, a, cell: str, logs: str, condition: str, base_env: dict) -> dict:
        """The child's environment for one cell: ``base_env`` plus the isolation."""
        return dict(base_env)

    def wire(self, condition: str, cell: str, logs: str, reg: str, rec_id: str) -> Wiring:
        """The hook wiring for one cell; an empty Wiring where nothing is hooked."""
        return Wiring()

    def argv(self, a, cmd: str, prompt: str, wiring: Wiring) -> list[str]:
        raise NotImplementedError

    def events(self, logs: str) -> list[Event]:
        raise NotImplementedError

    #: Files in a cell's logs that one run leaves and the next must not read:
    #: an `--only` re-run reuses the directory (stop condition 1 reads the log).
    stale_logs: tuple = ("hook-out.log",)

    def collect(self, a, cell: str, logs: str) -> None:
        """Right after the agent exits, before any metric is read: copy into
        `logs` what the transcript reader needs. Never raises."""

    def finish(self, a, cell: str, logs: str) -> None:
        """After the agent ran, before the worktree goes: keep what the logs
        need, remove what the cell's isolation made."""

    def exit_label(self, code):
        """The row's `exit` for the agent's exit code: a harness whose agent
        exits with its own failure codes names them, as "timeout" is named."""
        return code

    def instruction_file(self) -> str:
        """The file the `agents` condition appends its block to."""
        return "AGENTS.md"

    def instruction_window(self) -> int | None:
        """Bytes of the instruction file the agent reads, when it reads only
        its head and cannot be told otherwise; None when it reads all of it.
        The `agents` condition places the task's record inside a window."""
        return None

    def check_args(self, a) -> None:
        """Before anything is created: ValueError for flags this harness cannot run with."""

    def resolve_effort(self, model: str, effort: str | None) -> str | None:
        """The effort a row records. ValueError for a contradictory pair."""
        return effort

    def version(self, cmd: str) -> str:
        """The agent's own --version line, or "" when it prints none."""
        import subprocess
        try:
            out = subprocess.run([cmd, "--version"], capture_output=True, text=True,
                                 timeout=30, check=False)
        except (OSError, subprocess.SubprocessError):  # @reg 0535
            return ""
        lines = (out.stdout or out.stderr).strip().splitlines()
        return lines[0] if out.returncode == 0 and lines else ""
