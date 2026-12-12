"""`reg hook` in Antigravity CLI (agy): its payloads, its queue, its answer (ADR-0564).

agy's PostToolUse cannot add context: its output is `{}` or `overwriteResult`,
which replaces the tool's result without seeing it. Context enters through
PreInvocation, which runs before every model call -- the first of a turn
(`invocationNum` 0) and each one after tool results come back. So the hook
splits Claude Code's PostToolUse in two:

  PostToolUse    queues the path of a file a tool wrote, keyed by the
                 conversation, and answers `{}`
  PreInvocation  at a turn's start, asks for the files the prompt names (Claude's
                 UserPromptSubmit); every time, for each queued file (Claude's
                 PostToolUse); and injects the answers as one system message

The records reach the model on the call right after the edit, the same call
Claude Code's PostToolUse context reaches.

agy runs a hook in the directory that holds hooks.json, never in the
workspace, so the repository is found from the payload's `cwd` (reg.py's
`_hook_agy`). It parses a hook's output strictly: an unknown key makes the
whole answer invalid, and agy then injects nothing without a word. So the
answer is built here, in exactly the shape its PreInvocation contract names.

The bench drives agy through its own relay (reglib/harness/agy_relay.py), which
keeps its queue beside a cell's logs; this module is the same split for a
person's sessions.
"""
from __future__ import annotations

import os
import re

#: A tool that writes a file, by agy's name for it (edit_file, write_file,
#: write_to_file, replace_file_content, create_file ...). The hooks.json
#: matcher `reg setup agy` writes is the same set.
EDITS = re.compile(r"edit|write|create|replace", re.I)
MATCHER = ".*(edit|write|create|replace).*"
#: The argument that names the file, by tool.
PATH_ARGS = ("Path", "AbsolutePath", "TargetFile", "FilePath")
#: The queue file's prefix in the hook's state directory. A sanitised session
#: name never holds a '+', so a queue cannot be read as a session's state.
QUEUE_PREFIX = "+agy-queue-"


def is_agy(payload: dict) -> bool:
    """agy's payloads are camelCase (`hookEventName`); Claude's and Codex's are not."""
    return "hookEventName" in payload and "hook_event_name" not in payload


def edited_path(payload: dict) -> str | None:
    """The absolute path a PostToolUse payload's tool wrote, or None."""
    call = payload.get("toolCall")
    if not isinstance(call, dict) or not EDITS.search(str(call.get("name", ""))):
        return None
    args = call.get("args")
    if not isinstance(args, dict):
        return None
    for key in PATH_ARGS:
        value = args.get(key)
        if isinstance(value, str) and value.strip():
            cwd = str(payload.get("cwd") or "")
            return os.path.normpath(os.path.join(cwd, value.strip()))
    return None


def queue_file(state_dir: str | None, payload: dict) -> str | None:
    """This conversation's queue, or None: no state directory, or no
    conversation to key it by (a shared queue would hand one conversation's
    edits to another)."""
    if not state_dir:
        return None
    safe = re.sub(r"[^A-Za-z0-9._-]", "_", str(payload.get("conversationId") or ""))[:128]
    if not safe or safe in (".", ".."):
        return None
    return os.path.join(state_dir, QUEUE_PREFIX + safe)


def enqueue(queue: str, path: str) -> None:
    """One line per edit. An append is one write, so two tool calls finishing at
    once interleave whole lines."""
    fd = os.open(queue, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600)
    try:
        os.write(fd, (path.replace("\n", " ") + "\n").encode("utf-8"))
    finally:
        os.close(fd)


def drain(queue: str) -> list[str]:
    """The queued paths, each once, in order; the queue is emptied. Moved aside
    first, so an edit queued while this reads lands in a fresh queue."""
    taken = f"{queue}.{os.getpid()}"
    try:
        os.replace(queue, taken)
    except FileNotFoundError:
        return []  # no queue: nothing was edited since the last call  @reg 0564
    try:
        with open(taken, encoding="utf-8", errors="replace") as fh:
            lines = [line.strip() for line in fh]
    finally:
        os.unlink(taken)
    return list(dict.fromkeys(line for line in lines if line))


def answer(text: str) -> dict:
    """PreInvocation's answer: `{}`, or the one system message agy injects."""
    if not text.strip():
        return {}
    return {"injectSteps": [{"systemMessage": {"systemMessage": text}}]}
