"""Antigravity CLI: `agy -p ... --output-format stream-json`.

Isolation is a HOME of its own per cell. agy reads its login, settings, global
rules (GEMINI.md, AGENTS.md), skills, plugins and global hooks.json from under
`~/.gemini`, so a cell whose HOME holds only the copied login sees none of the
user's own setup. A fresh HOME was checked to start agy signed out with no
user config; that the copied token signs it back in is an assumption the smoke
run settles first.

The hook is a relay (`agy_relay.py`), because agy's PostToolUse cannot add
context: its output is `{}`. Context enters through PreInvocation, before each
model turn, as a system message. The relay's first PreInvocation delivers what
`reg hook` gives for the prompt, as Claude Code's UserPromptSubmit does; after
that, PostToolUse queues each edited path and the next PreInvocation delivers
its records -- one model step later than Claude's PostToolUse.

Two transcripts: the stream on stdout (`transcript.jsonl`) carries tool calls
but none of the model's text, so after the run the full transcript agy keeps in
the cell's home is copied to `agy-transcript.jsonl` and read instead.
"""
from __future__ import annotations

import collections
import json
import os
import re
import shlex
import shutil
import sys
import tempfile

from reglib.harness.base import HOOKED, REG_PY, Event, Harness, Wiring

#: Config locations agy could read in place of HOME's.
XDG_DIRS = frozenset({"XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME"})
#: The effort an agy model id ends in.
EFFORT_SUFFIX = re.compile(r"-(low|medium|high|xhigh|max)$")
RELAY = os.path.join(os.path.dirname(os.path.abspath(__file__)), "agy_relay.py")
TOKEN = os.path.join(".gemini", "antigravity-cli", "antigravity-oauth-token")
#: The one setting every cell gets: shell commands allowed in headless mode,
#: which otherwise denies them all and makes `bare` a hobbled agent rather than
#: a control (pre-registration stop condition 7). The same in every condition.
SETTINGS = json.dumps({"permissions": {"allow": ["command(*)"]}})

#: agy's tool names onto the normalised ones, and the argument holding each's
#: path or command. Observed in a recorded session: read_file, edit_file and
#: run_command; the rest are agy's documented names for the same kinds.
TOOL_NAMES = {"run_command": "bash", "read_file": "read", "view_file": "read",
              "edit_file": "edit", "replace_file_content": "edit",
              "multi_replace_file_content": "edit", "write_to_file": "write",
              "create_file": "write", "grep_search": "grep", "find_by_name": "glob",
              "list_dir": "glob"}
PATH_ARGS = ("Path", "AbsolutePath", "TargetFile", "FilePath", "SearchPath")


def _tool_use(call_id: str, name: str, args) -> Event:
    args = args if isinstance(args, dict) else {}
    norm: dict = {"raw": args}
    if "CommandLine" in args:
        norm["command"] = str(args["CommandLine"])
    for key in PATH_ARGS:
        if key in args:
            norm["path"] = str(args[key])
            break
    if "Query" in args or "Pattern" in args:
        norm["pattern"] = str(args.get("Query", args.get("Pattern", "")))
    return Event("tool_use", id=call_id, tool=TOOL_NAMES.get(name, "other"), input=norm)


def _lines(path: str):
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                yield json.loads(line)
            except ValueError:  # @reg 0534
                continue


def full_events(path: str) -> list[Event]:
    """Events from agy's full transcript: one step per line, in order.

    A tool's output arrives as the next `GENERIC` step, with no call id, so
    each is matched to the oldest call still unanswered.
    """
    out: list[Event] = []
    pending: collections.deque = collections.deque()
    for step in _lines(path):
        if not isinstance(step, dict):
            continue
        kind, idx = step.get("type"), step.get("step_index")
        if kind == "SYSTEM_MESSAGE":
            out.append(Event("context", text=str(step.get("content", ""))))
        elif kind == "PLANNER_RESPONSE":
            if step.get("content"):
                out.append(Event("text", text=str(step["content"])))
            for i, call in enumerate(step.get("tool_calls") or []):
                if isinstance(call, dict):
                    cid = f"s{idx}.{i}"
                    pending.append(cid)
                    out.append(_tool_use(cid, str(call.get("name", "")), call.get("args")))
        elif kind == "GENERIC" and pending:
            out.append(Event("tool_result", id=pending.popleft(),
                             text=str(step.get("content", "")) + str(step.get("error", ""))))
    return out


def stream_events(path: str) -> list[Event]:
    """Events from the stdout stream: tool calls and their outputs, and the
    final response as text. Used only when the full transcript is missing."""
    out: list[Event] = []
    for obj in _lines(path):
        if not isinstance(obj, dict):
            continue
        up = obj.get("step_update")
        if isinstance(up, dict) and up.get("step_type") == "tool" \
                and up.get("state") in ("DONE", "ERROR"):
            info = up.get("tool_info") or {}
            cid = f"s{up.get('step_index')}"
            out.append(_tool_use(cid, str(info.get("name", up.get("tool_name", ""))),
                                 info.get("parameters")))
            out.append(Event("tool_result", id=cid,
                             text=str(info.get("output", "")) + json.dumps(info.get("error", ""))))
        res = obj.get("result")
        if isinstance(res, dict) and res.get("response"):
            out.append(Event("text", text=str(res["response"])))
    return out


class AgyHarness(Harness):
    name = "agy"
    supported = frozenset({"bare", "asis", "hook", "hook-rule", "agents"})
    default_cmd = "agy"

    stale_logs = ("hook-out.log", "agy-relay-state.json", "agy-edits.txt",
                  "agy-transcript.jsonl", "relay-errors.log", "home.txt")

    def prepare(self, a, out: str) -> None:
        self.out = out
        self._homes: dict = {}
        self.token = os.path.join(os.path.expanduser("~"), TOKEN)
        if not os.path.isfile(self.token):
            self.token = None
            if not os.environ.get("GEMINI_API_KEY"):
                print(f"warning: no {TOKEN} under {os.path.expanduser('~')} and no "
                      f"GEMINI_API_KEY in the environment; a real model will fail "
                      f"to sign in from a cell's fresh home", file=sys.stderr)

    def home(self, logs: str) -> str:
        """This cell's HOME: a fresh temp directory, outside --out.

        Never a path naming the cell: the agent sees $HOME, and a name like
        `fx-hook-retry-jitter-r1` would hand it the task and its own arm
        (ADR-0484). Never under --out either, where `$HOME/..` would reach
        the other cells' logs and hook output.
        """
        if logs not in self._homes:
            self._homes[logs] = os.path.join(tempfile.mkdtemp(prefix=""), "home")
        return self._homes[logs]

    def cell_env(self, a, cell: str, logs: str, condition: str, base_env: dict) -> dict:
        """A HOME built for this cell alone: the login, and the hooks if hooked.

        Per cell, never per invocation: the hooks live in it, and a home shared
        with a `bare` cell would hook the control.
        """
        home = self.home(logs)
        shutil.rmtree(home, ignore_errors=True)
        os.makedirs(home, mode=0o700)
        # agy's own variables (a parent IDE's language server, account and
        # project) and XDG's config dirs are other ways to the user's setup
        # than HOME, so none reaches the child; GEMINI_API_KEY does, as a login.
        base_env = {k: v for k, v in base_env.items()
                    if not k.startswith(("ANTIGRAVITY_", "AGY_"))
                    and k not in XDG_DIRS}
        if self.token:
            dst = os.path.join(home, TOKEN)
            os.makedirs(os.path.dirname(dst), mode=0o700)
            shutil.copyfile(self.token, dst)
            os.chmod(dst, 0o600)
        if condition in HOOKED:
            run = (f"python3 -B {shlex.quote(RELAY)} {{}} {shlex.quote(logs)} "
                   f"{shlex.quote(REG_PY)}")
            hooks = {"reg-bench": {
                "PreInvocation": [{"type": "command", "command": run.format("pre"),
                                   "timeout": 60}],
                "PostToolUse": [{"matcher": "*", "hooks": [
                    {"type": "command", "command": run.format("post"), "timeout": 30}]}],
            }}
            path = os.path.join(home, ".gemini", "config", "hooks.json")
            os.makedirs(os.path.dirname(path), mode=0o700)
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
        return dict(base_env, HOME=home)

    def wire(self, condition: str, cell: str, logs: str, reg: str, rec_id: str) -> Wiring:
        if condition not in HOOKED:
            return Wiring()
        return Wiring(hook_log=os.path.join(logs, "hook-out.log"))

    def argv(self, a, cmd: str, prompt: str, wiring: Wiring) -> list[str]:
        argv = [cmd, "-p", prompt, "--output-format", "stream-json",
                "--model", a.model, "--mode", "accept-edits", "--settings", SETTINGS]
        # Only an effort given on the command line, never one read off the id:
        # the id already says it.
        if getattr(a, "effort_flag", None):
            argv += ["--effort", a.effort_flag]
        return argv + list(wiring.extra_argv)

    def collect(self, a, cell: str, logs: str) -> None:
        """Copy agy's full transcript into the logs, before metrics are read.

        A copy that fails is said and the cell goes on: the stream still
        carries the tool calls, and the row is not thrown away.
        """
        home = self.home(logs)
        conv = None
        stream = os.path.join(logs, "transcript.jsonl")
        if os.path.isfile(stream):
            for obj in _lines(stream):
                if isinstance(obj, dict) and obj.get("conversation_id"):
                    conv = obj["conversation_id"]
                    break
        src = (os.path.join(home, ".gemini", "antigravity-cli", "brain", conv,
                            ".system_generated", "logs", "transcript_full.jsonl")
               if conv else None)
        try:
            if not src or not os.path.isfile(src):
                raise FileNotFoundError(src or "no conversation id in the stream")
            shutil.copyfile(src, os.path.join(logs, "agy-transcript.jsonl"))
        except OSError as exc:  # @reg 0541
            print(f"warning: {os.path.basename(logs)}: could not keep agy's full "
                  f"transcript ({exc}); its text is missing from the metrics",
                  file=sys.stderr)

    def finish(self, a, cell: str, logs: str) -> None:
        """Remove the cell's home, and the temp directory holding it."""
        home = self._homes.pop(logs, None)
        if home:
            shutil.rmtree(os.path.dirname(home), ignore_errors=True)

    def events(self, logs: str) -> list[Event]:
        full = os.path.join(logs, "agy-transcript.jsonl")
        if os.path.isfile(full):
            return full_events(full)
        stream = os.path.join(logs, "transcript.jsonl")
        return stream_events(stream) if os.path.isfile(stream) else []

    def instruction_file(self) -> str:
        return "AGENTS.md"

    def instruction_window(self) -> int | None:
        """agy cuts AGENTS.md after about 21.6 KB and has no setting to raise
        it (ASMP-0554); 21000 keeps a margin below what the probe saw."""
        return 21000

    def resolve_effort(self, model: str, effort: str | None) -> str | None:
        """agy's model ids carry an effort (`gemini-4-hydrogen-high`): that is
        the row's effort, and an --effort saying otherwise is refused rather
        than left to whichever of the two agy would honour."""
        m = EFFORT_SUFFIX.search(model)
        if not m:
            return effort
        if effort and effort != m.group(1):
            raise ValueError(f"--model {model} already says effort {m.group(1)}; "
                             f"drop --effort or make it {m.group(1)}")
        return m.group(1)
