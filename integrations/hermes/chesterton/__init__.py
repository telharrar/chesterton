"""Hermes Agent plugin: the decision-registry records reg keeps, shown to the agent (ADR-0565).

Two hooks, each answered by `reg hook`, the same command Claude Code's and
Codex's hooks run, fed the payload shape it reads:

  pre_llm_call           once per turn, before the loop: the records for the
                         files the user's message names, as context appended to it
  transform_tool_result  after write_file or patch: the records for each file the
                         tool changed, added to its JSON result as `registry_records`

Hermes's shell hooks cannot do the second: their only context channel is
pre_llm_call, once per turn. An in-process plugin can rewrite a tool's result,
and Hermes hands it the result, so the records ride on the answer the model
reads next, with every field Hermes wrote kept.

Which reg: REG_BIN when it names one; else the reg of the install this plugin
is linked into (`reg setup hermes` links it from the reg that ran it); else a
`reg` on PATH. When none runs, the agent is told once per session, because a
plugin that cannot run reg otherwise looks exactly like "no record applies".

Stdlib only. Every failure is swallowed into "no change": a plugin must never
cost the agent a tool result or a turn.
"""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys

#: The tools whose JSON result names the files they changed (`files_modified`).
EDIT_TOOLS = frozenset({"write_file", "patch"})
#: Seconds. `reg hook` answers in a fifth of a second.
TIMEOUT = 20
_told: set = set()


def _install_reg() -> list | None:
    """The reg of the install this file really lives in: a checkout's reg.py
    beside reglib/, or the `bin/reg` of the environment a wheel is installed in."""
    here = os.path.dirname(os.path.realpath(__file__))
    for parent in [here] + _parents(here):
        script = os.path.join(parent, "reg.py")
        if os.path.isfile(script) and os.path.isdir(os.path.join(parent, "reglib")):
            return [sys.executable, script]
        console = os.path.join(parent, "bin", "reg")
        if os.path.isfile(console) and os.access(console, os.X_OK):
            return [console]
    return None


def _parents(path: str, depth: int = 10) -> list:
    out = []
    for _ in range(depth):
        parent = os.path.dirname(path)
        if parent == path:
            break
        out.append(parent)
        path = parent
    return out


def _reg() -> list | None:
    """The command that runs reg, or None when there is none to run."""
    named = os.environ.get("REG_BIN", "")
    if named:
        if not os.path.isfile(named):
            return None
        return [sys.executable, named] if named.endswith(".py") else [named]
    found = _install_reg()
    if found:
        return found
    on_path = shutil.which("reg")
    return [on_path] if on_path else None


def _ask(payload: dict, cwd: str) -> str:
    """`reg hook`'s additionalContext for one Claude-shaped payload, run from
    `cwd` so reg finds the repository above it; "" when it has nothing to say."""
    cmd = _reg()
    if cmd is None:
        session = str(payload.get("session_id") or "")
        if session in _told:
            return ""
        _told.add(session)
        return ("reg hook: no reg CLI was found (REG_BIN unset or wrong, and none beside this "
                "plugin or on PATH), so the decision registry was NOT consulted this session. "
                "Run `reg query --file <path>` by hand. Said once per session.")
    proc = subprocess.run(cmd + ["hook"], input=json.dumps(payload), cwd=cwd,
                          capture_output=True, text=True, timeout=TIMEOUT, check=False)
    if not proc.stdout.strip():
        return ""
    out = json.loads(proc.stdout)
    return str(out.get("hookSpecificOutput", {}).get("additionalContext", ""))


def _session_cwd(task_id) -> str:
    """Where this session's relative paths resolve: Hermes's record of the
    task's terminal cwd, else TERMINAL_CWD, else this process's cwd."""
    try:
        from tools.terminal_tool import tool_session_cwd  # Hermes's own resolver
        recorded = tool_session_cwd(task_id)
        if recorded and os.path.isdir(recorded):
            return recorded
    except Exception:  # noqa: BLE001 -- outside Hermes, or another version of it
        pass
    configured = os.environ.get("TERMINAL_CWD", "")
    return configured if os.path.isdir(configured) else os.getcwd()


def _text(message) -> str:
    """A user message as text: a multimodal turn is a list of content parts."""
    if isinstance(message, str):
        return message
    if isinstance(message, list):
        return " ".join(str(p.get("text", "")) for p in message if isinstance(p, dict))
    return ""


def pre_llm_call(session_id="", user_message="", task_id=None, **_kwargs):
    try:
        text = _ask({"hook_event_name": "UserPromptSubmit", "session_id": str(session_id or ""),
                     "prompt": _text(user_message)}, _session_cwd(task_id))
    except Exception:  # noqa: BLE001 -- never cost the agent its turn
        return None
    return {"context": text} if text else None


def transform_tool_result(tool_name="", args=None, result="", session_id="", **_kwargs):
    if tool_name not in EDIT_TOOLS or not isinstance(result, str):
        return None
    try:
        data = json.loads(result)
        if not isinstance(data, dict) or data.get("error"):
            return None
        files = data.get("files_modified") or ([data["resolved_path"]]
                                               if data.get("resolved_path") else [])
        texts = []
        for path in dict.fromkeys(f for f in files if isinstance(f, str) and os.path.isabs(f)):
            folder = os.path.dirname(path)
            if os.path.isdir(folder):
                texts.append(_ask({"hook_event_name": "PostToolUse",
                                   "session_id": str(session_id or ""),
                                   "tool_name": f"hermes:{tool_name}",
                                   "tool_input": {"file_path": path}}, folder))
        records = "\n\n".join(t for t in texts if t)
        if not records:
            return None
        data["registry_records"] = records
        return json.dumps(data, ensure_ascii=False)
    except Exception:  # noqa: BLE001 -- never cost the agent the tool's own result
        return None


def register(ctx):
    ctx.register_hook("pre_llm_call", pre_llm_call)
    ctx.register_hook("transform_tool_result", transform_tool_result)
