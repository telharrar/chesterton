"""Codex CLI: `codex exec --json ... -- <prompt>`.

Isolation is a HOME of its own per cell, with CODEX_HOME inside it. CODEX_HOME
alone is not enough: Codex reads skills from `~/.agents/skills`, where `reg
setup skills` links the decision-registry skill, and runs commands through the
user's login shell, which reads HOME's dotfiles. The home holds only a copy of
`auth.json`; `--ignore-user-config` and `--ignore-rules` are a second layer.

Hooks: Codex takes Claude's hooks.json shape and events (ADR-0504), so a hooked
cell's CODEX_HOME gets `reg hook` on UserPromptSubmit and on PostToolUse for
`apply_patch`. Codex skips a hook nobody approved, silently, when run
non-interactively; `--dangerously-bypass-hook-trust` runs it, and is passed in
every condition so the arms differ only in what the home holds. An edit made
through the shell (`sed -i`) fires no PostToolUse, as a Bash edit fires no
Edit hook on Claude: prompt-time delivery is the part every harness shares.

Codex has no Read tool -- it reads with `cat` -- so `read` is not measured on
it (`measures_read`), and the table says n/a rather than a structural 0.

The transcript is the stdout stream: one `item.started` and one
`item.completed` per item, each carrying the whole item; only completed ones
are read. Verified against codex-cli 0.171.0 (tests/fixtures/codex).
"""
from __future__ import annotations

import json
import os
import shlex
import shutil
import sys
import tempfile

from reglib.harness.base import HOOKED, REG_PY, Event, Harness, Wiring

#: Config locations a child could read in place of HOME's.
XDG_DIRS = frozenset({"XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME"})
#: Logins a child may still use from the environment.
KEYS = frozenset({"CODEX_API_KEY", "OPENAI_API_KEY"})
#: Shells Codex wraps a command in (`/usr/bin/zsh -lc '<command>'`).
SHELLS = frozenset({"sh", "bash", "zsh", "dash", "fish"})
#: Codex's AGENTS.md budget in a cell: 8 MiB, against a 270 KB agents block on repository A.
PROJECT_DOC_MAX_BYTES = 8 * 1024 * 1024


def _unwrap(command: str) -> str:
    """The command the model wrote, out of Codex's `<shell> -lc '<command>'`."""
    try:
        argv = shlex.split(command)
    except ValueError:
        return command
    if len(argv) == 3 and argv[1] in ("-lc", "-c") \
            and os.path.basename(argv[0]) in SHELLS:
        return argv[2]
    return command


def events(path: str) -> list[Event]:
    """Events from `codex exec --json`: completed items, in order.

    agent_message is the model's text; command_execution a bash call whose
    result is its aggregated output, matched by item id; file_change one edit
    per changed path. `error` items are Codex's own notices, and reasoning is
    not text the model addressed to anyone, so neither counts.
    """
    out: list[Event] = []
    if not os.path.isfile(path):
        return out
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except ValueError:  # @reg 0534
                continue
            if not isinstance(obj, dict) or obj.get("type") != "item.completed":
                continue
            item = obj.get("item")
            if not isinstance(item, dict):
                continue
            kind, iid = item.get("type"), str(item.get("id", ""))
            if kind == "agent_message" and item.get("text"):
                out.append(Event("text", text=str(item["text"])))
            elif kind == "command_execution":
                raw = {"command": str(item.get("command", ""))}
                out.append(Event("tool_use", id=iid, tool="bash",
                                 input={"raw": raw, "command": _unwrap(raw["command"])}))
                out.append(Event("tool_result", id=iid,
                                 text=str(item.get("aggregated_output") or "")))
            elif kind == "file_change":
                for ch in item.get("changes") or []:
                    if isinstance(ch, dict) and ch.get("path"):
                        out.append(Event("tool_use", id=iid, tool="edit",
                                         input={"raw": ch, "path": str(ch["path"])}))
            elif kind in ("mcp_tool_call", "web_search"):
                out.append(Event("tool_use", id=iid, tool="other", input={"raw": item}))
    return out


class CodexHarness(Harness):
    name = "codex"
    supported = frozenset({"bare", "asis", "hook", "hook-rule", "agents"})
    default_cmd = "codex"
    measures_read = False
    stale_logs = ("hook-out.log", "home.txt")

    def prepare(self, a, out: str) -> None:
        self._homes: dict = {}
        src = os.environ.get("CODEX_HOME") or os.path.join(os.path.expanduser("~"), ".codex")
        self.auth = os.path.join(src, "auth.json")
        if not os.path.isfile(self.auth):
            self.auth = None
            if not (os.environ.get("OPENAI_API_KEY") or os.environ.get("CODEX_API_KEY")):
                print(f"warning: no auth.json under {src} and no OPENAI_API_KEY or "
                      f"CODEX_API_KEY in the environment; a real model will fail to "
                      f"sign in from a cell's fresh home", file=sys.stderr)

    def home(self, logs: str) -> str:
        """This cell's HOME: a fresh temp directory, outside --out, named for
        nothing (ADR-0484)."""
        if logs not in self._homes:
            self._homes[logs] = os.path.join(tempfile.mkdtemp(prefix=""), "home")
        return self._homes[logs]

    def cell_env(self, a, cell: str, logs: str, condition: str, base_env: dict) -> dict:
        """A HOME built for this cell alone: the login, and the hooks if hooked."""
        home = self.home(logs)
        shutil.rmtree(home, ignore_errors=True)
        codex_home = os.path.join(home, ".codex")
        os.makedirs(codex_home, mode=0o700)
        # A parent Codex session's variables and XDG's config dirs are other
        # ways to the user's setup than HOME; ZDOTDIR is the login shell's.
        base_env = {k: v for k, v in base_env.items()
                    if (not k.startswith("CODEX_") or k in KEYS)
                    and k not in XDG_DIRS and k != "ZDOTDIR"}
        if self.auth:
            dst = os.path.join(codex_home, "auth.json")
            shutil.copyfile(self.auth, dst)
            os.chmod(dst, 0o600)
        if condition in HOOKED:
            log = os.path.join(logs, "hook-out.log")
            cmd = f"python3 -B {shlex.quote(REG_PY)} hook | tee -a {shlex.quote(log)}"
            hook = {"type": "command", "command": cmd, "timeout": 30}
            hooks = {"hooks": {
                "UserPromptSubmit": [{"hooks": [hook]}],
                "PostToolUse": [{"matcher": "^apply_patch$", "hooks": [hook]}],
            }}
            path = os.path.join(codex_home, "hooks.json")
            with open(path, "w", encoding="utf-8") as fh:
                json.dump(hooks, fh, indent=2)
                fh.write("\n")
            os.chmod(path, 0o600)
        # What the session starts with, kept beside the logs: the home is
        # removed after the cell, and stop condition 5 asks what bare's held.
        with open(os.path.join(logs, "home.txt"), "w", encoding="utf-8") as fh:
            for root, _dirs, files in sorted(os.walk(home)):
                for f in sorted(files):
                    fh.write(os.path.relpath(os.path.join(root, f), home) + "\n")
        return dict(base_env, HOME=home, CODEX_HOME=codex_home)

    def wire(self, condition: str, cell: str, logs: str, reg: str, rec_id: str) -> Wiring:
        if condition not in HOOKED:
            return Wiring()
        return Wiring(hook_log=os.path.join(logs, "hook-out.log"))

    def argv(self, a, cmd: str, prompt: str, wiring: Wiring) -> list[str]:
        argv = [cmd, "exec", "--json", "--ephemeral", "--ignore-user-config",
                "--ignore-rules", "--dangerously-bypass-hook-trust",
                "--sandbox", "workspace-write", "--skip-git-repo-check", "-m", a.model,
                # Codex loads only the first 32 KiB of AGENTS.md by default; the agents block
                # follows the repository's own instructions, so a deep registry's lands past the
                # cut. Raised in every arm, so the arms still differ only by their condition.
                "-c", f"project_doc_max_bytes={PROJECT_DOC_MAX_BYTES}"]
        if getattr(a, "effort", None):
            argv += ["-c", f'model_reasoning_effort="{a.effort}"']
        return argv + list(wiring.extra_argv) + ["--", prompt]

    def finish(self, a, cell: str, logs: str) -> None:
        """Remove the cell's home, and the temp directory holding it."""
        home = self._homes.pop(logs, None)
        if home:
            shutil.rmtree(os.path.dirname(home), ignore_errors=True)

    def events(self, logs: str) -> list[Event]:
        return events(os.path.join(logs, "transcript.jsonl"))

    def instruction_file(self) -> str:
        return "AGENTS.md"
