"""A model behind an OpenAI-compatible API, driven by reg's own loop.

The agent is `api_loop.py`, run with the cell as its working directory like
any harness's agent, under the interpreter `--agent-cmd` names (default: the
one running reg). It loads nothing from the user's home, so its isolation is
an empty HOME of its own per cell -- for the model's shell, whose `~` would
otherwise be the user's -- and no `BASH_ENV`/`ENV` for that shell to source.

Every condition is delivered by the loop itself: `hook` and `hook-rule` call
`reg hook` with Claude-shaped payloads, and `rules` emulates Claude Code's
path-scoped rules from the rendered `.claude/rules/`. The loop writes
normalised events directly, so `events` only reads them back.
"""
from __future__ import annotations

import json
import os
import re
import shlex
import shutil
import sys
import tempfile

from reglib.harness.base import HOOKED, REG_PY, Event, Harness, Wiring

LOOP = os.path.join(os.path.dirname(os.path.abspath(__file__)), "api_loop.py")
#: The loop's exit codes, as the row's `exit`; both are errors, never verdicts.
EXITS = {3: "max-turns", 4: "api-error"}
#: Startup files a non-interactive shell would source instead of HOME's.
SHELL_STARTUP = frozenset({"BASH_ENV", "ENV", "ZDOTDIR"})


class ApiHarness(Harness):
    name = "api"
    supported = frozenset({"bare", "asis", "hook", "rules", "agents", "hook-rule"})
    default_cmd = sys.executable or "python3"
    stale_logs = ("hook-out.log", "api-raw.jsonl")

    def check_args(self, a) -> None:
        if not getattr(a, "base_url", None):
            raise ValueError("--harness api needs --base-url, the endpoint serving "
                             "/chat/completions")
        if a.max_turns < 1:
            raise ValueError("--max-turns must be at least 1")

    def prepare(self, a, out: str) -> None:
        self._homes: dict = {}
        if not os.environ.get(a.api_key_env):
            print(f"warning: ${a.api_key_env} is not set; an endpoint that needs a key "
                  f"will refuse every cell", file=sys.stderr)

    def cell_env(self, a, cell: str, logs: str, condition: str, base_env: dict) -> dict:
        home = os.path.join(tempfile.mkdtemp(prefix=""), "home")
        os.makedirs(home, mode=0o700)
        self._homes[logs] = home
        env = {k: v for k, v in base_env.items() if k not in SHELL_STARTUP}
        return dict(env, HOME=home)

    def wire(self, condition: str, cell: str, logs: str, reg: str, rec_id: str) -> Wiring:
        argv = ["--logs", logs]
        hook_log = None
        if condition in HOOKED:
            argv += ["--hook", f"python3 -B {shlex.quote(REG_PY)} hook"]
            hook_log = os.path.join(logs, "hook-out.log")
        if condition == "rules":
            argv += ["--rules-dir", os.path.join(cell, ".claude", "rules")]
        return Wiring(extra_argv=tuple(argv), hook_log=hook_log)

    def argv(self, a, cmd: str, prompt: str, wiring: Wiring) -> list[str]:
        argv = [cmd, "-B", LOOP, "--base-url", a.base_url, "--model", a.model,
                "--api-key-env", a.api_key_env, "--max-turns", str(a.max_turns)]
        if getattr(a, "effort", None):
            argv += ["--effort", a.effort]
        if getattr(a, "api_backoff", None) is not None:
            argv += ["--backoff", str(a.api_backoff)]
        return argv + list(wiring.extra_argv) + ["--", prompt]

    def exit_label(self, code):
        return EXITS.get(code, code)

    def finish(self, a, cell: str, logs: str) -> None:
        home = self._homes.pop(logs, None)
        if home:
            shutil.rmtree(os.path.dirname(home), ignore_errors=True)

    def events(self, logs: str) -> list[Event]:
        out: list[Event] = []
        path = os.path.join(logs, "transcript.jsonl")
        if not os.path.isfile(path):
            return out
        with open(path, encoding="utf-8", errors="replace") as fh:
            for line in fh:
                try:
                    d = json.loads(line)
                    out.append(Event(str(d["kind"]), id=str(d.get("id", "")),
                                     tool=str(d.get("tool", "")),
                                     input=d.get("input") or {}, text=str(d.get("text", ""))))
                except (ValueError, KeyError, TypeError):  # @reg 0534
                    continue
        return out

    def instruction_file(self) -> str:
        return "AGENTS.md"

    def version(self, cmd: str) -> str:
        """The loop ships with reg, so its version is reg's."""
        try:
            with open(REG_PY, encoding="utf-8") as fh:
                m = re.search(r'^__version__ = "([^"]+)"', fh.read(), re.M)
        except OSError:  # @reg 0535
            m = None
        return f"reg api loop {m.group(1)}" if m else "reg api loop"
