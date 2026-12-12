"""agy's hook for `reg bench`: relays `reg hook` through PreInvocation.

    python3 -B agy_relay.py pre|post <logs> <reg.py>      (payload on stdin)

agy's PostToolUse can add no context, so the relay splits Claude Code's hook in
two. `post` queues the path of every file a tool edited, in
`<logs>/agy-edits.txt`, and answers `{}`. `pre` runs before each model turn:
the first time, it asks `reg hook` what the prompt's files carry (Claude's
UserPromptSubmit); every time, it asks what each newly queued path carries
(Claude's PostToolUse), and injects the answers as one system message. What was
delivered is kept in `<logs>/agy-relay-state.json`, so nothing is delivered
twice, and `reg hook`'s raw output is appended to `<logs>/hook-out.log`, whose
absence is stop condition 1.

Stdlib only and standalone: agy runs it from its config directory, not from
reg's.
"""
from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import traceback

#: A tool that changed a file, by agy's name for it, and the argument naming it.
EDITS = re.compile(r"edit|write|create|replace", re.I)
PATH_ARGS = ("Path", "AbsolutePath", "TargetFile", "FilePath")


def _relative(path: str, cwd: str) -> str | None:
    full = os.path.normpath(os.path.join(cwd, path))
    root = os.path.normpath(cwd)
    if full == root or not full.startswith(root + os.sep):
        return None
    return os.path.relpath(full, root)


def _ask(reg: str, cwd: str, payload: dict, logs: str) -> str:
    """`reg hook` on one Claude-shaped payload; its additionalContext, or ""."""
    proc = subprocess.run(["python3", "-B", reg, "--root", cwd, "hook"], cwd=cwd,
                          input=json.dumps(payload), text=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    with open(os.path.join(logs, "hook-out.log"), "a", encoding="utf-8") as fh:
        fh.write(proc.stdout)
    if not proc.stdout.strip():
        return ""
    return str(json.loads(proc.stdout)["hookSpecificOutput"].get("additionalContext", ""))


def post(payload: dict, logs: str) -> None:
    call = payload.get("toolCall") or {}
    if not EDITS.search(str(call.get("name", ""))):
        return
    args = call.get("args") or {}
    cwd = str(payload.get("cwd") or "")
    for key in PATH_ARGS:
        if key in args:
            rel = _relative(str(args[key]), cwd)
            if rel:
                with open(os.path.join(logs, "agy-edits.txt"), "a", encoding="utf-8") as fh:
                    fh.write(rel + "\n")
            return


def pre(payload: dict, logs: str, reg: str) -> str:
    """The text to inject before this turn; "" when there is nothing new."""
    cwd = str(payload["cwd"])
    session = str(payload.get("conversationId") or "agy")
    state_path = os.path.join(logs, "agy-relay-state.json")
    state = {"prompted": False, "delivered": []}
    if os.path.isfile(state_path):
        with open(state_path, encoding="utf-8") as fh:
            state = json.load(fh)
    texts = []
    if not state["prompted"]:
        texts.append(_ask(reg, cwd, {"hook_event_name": "UserPromptSubmit",
                                     "session_id": session, "cwd": cwd,
                                     "prompt": str(payload.get("lastUserInput", ""))}, logs))
        state["prompted"] = True
    queue = os.path.join(logs, "agy-edits.txt")
    edited = []
    if os.path.isfile(queue):
        with open(queue, encoding="utf-8") as fh:
            edited = [ln.strip() for ln in fh if ln.strip()]
    for rel in dict.fromkeys(edited):
        if rel in state["delivered"]:
            continue
        texts.append(_ask(reg, cwd, {"hook_event_name": "PostToolUse",
                                     "session_id": session, "cwd": cwd,
                                     "tool_name": "Edit",
                                     "tool_input": {"file_path": os.path.join(cwd, rel)}},
                          logs))
        state["delivered"].append(rel)
    with open(state_path, "w", encoding="utf-8") as fh:
        json.dump(state, fh)
    return "\n\n".join(t for t in texts if t.strip())


def main(argv: list[str]) -> int:
    mode, logs, reg = argv[1], argv[2], argv[3]
    answer: dict = {}
    try:
        payload = json.loads(sys.stdin.read())
        if mode == "post":
            post(payload, logs)
        elif mode == "pre":
            text = pre(payload, logs, reg)
            if text:
                answer = {"injectSteps": [{"systemMessage": {"systemMessage": text}}]}
        else:
            raise ValueError(f"unknown mode {mode!r}")
    except Exception:  # noqa: BLE001 -- @reg 0536
        with open(os.path.join(logs, "relay-errors.log"), "a", encoding="utf-8") as fh:
            fh.write(traceback.format_exc())
        answer = {}
    print(json.dumps(answer))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
