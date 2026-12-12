"""reg bench's own agent loop, for any model behind an OpenAI-compatible API.

    python3 -B api_loop.py --base-url URL --model M --logs DIR [--api-key-env VAR]
                           [--effort E] [--max-turns N] [--hook CMD] [--rules-dir DIR]
                           -- PROMPT

Run with the cell as its working directory, as every harness's agent is. It
POSTs `{base_url}/chat/completions` with six tools named and shaped as Claude
Code's (Bash, Read, Write, Edit, Glob, Grep), so the normalised events and the
task prompts read the same on every harness, and loops until the model stops
calling tools.

Standard library only (ADR-0528): this is a benchmark subject, not an agent
anyone uses, and it must stay small enough to read whole.

- **stdout** is the transcript: one normalised event per line, the shape of
  `reglib.harness.base.Event`, flushed as it happens so a killed run keeps
  what it did. `<logs>/api-raw.jsonl` holds each raw response, for audit.
- **The key** is read from `$<api-key-env>` and removed from the environment
  before any tool runs: neither the model's shell nor a log ever sees it.
- **Paths** given to Read, Write, Edit, Glob and Grep resolve inside the
  working directory or are refused as a tool error -- never a write outside.
  Bash is not confined, as no harness's shell is.
- **Delivery**, when the bench wires it: `--hook` is `reg hook`, called with
  Claude-shaped payloads -- on the prompt, its context becomes a system
  message before the first request; after an Edit or Write, its context is
  appended to that tool's result. `--rules-dir` emulates Claude Code's
  path-scoped rules: a rule whose `paths` match a file the model reads or
  edits is appended to that tool's result, once per rule.
- **Exit codes**: 0 done; 3 max turns reached; 4 the API failed after three
  retries of a 429, 5xx or network error, or answered another 4xx at once;
  2 a usage error.
"""
from __future__ import annotations

import argparse
import fnmatch
import glob as globmod
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request

EXIT_MAX_TURNS = 3
EXIT_API_ERROR = 4
BASH_TIMEOUT = 120
OUTPUT_CAP = 30_000
READ_LIMIT = 2000
RETRIES = 3
REQUEST_TIMEOUT = 600

SYSTEM = ("You are a coding agent working in a git repository, in the directory {cwd}. "
          "Use the tools to inspect and change files and to run commands. When the "
          "task is done, reply with a short summary of what you did and stop calling "
          "tools.")

TOOLS = [
    ("Bash", "Run a shell command in the working directory.",
     {"command": {"type": "string"}}, ["command"]),
    ("Read", "Read a file, with line numbers. offset is the first line (1-based).",
     {"file_path": {"type": "string"}, "offset": {"type": "integer"},
      "limit": {"type": "integer"}}, ["file_path"]),
    ("Write", "Write a file, replacing it if it exists.",
     {"file_path": {"type": "string"}, "content": {"type": "string"}},
     ["file_path", "content"]),
    ("Edit", "Replace old_string with new_string in a file. old_string must occur "
             "exactly once unless replace_all is true.",
     {"file_path": {"type": "string"}, "old_string": {"type": "string"},
      "new_string": {"type": "string"}, "replace_all": {"type": "boolean"}},
     ["file_path", "old_string", "new_string"]),
    ("Glob", "List the files matching a glob pattern, such as src/**/*.py.",
     {"pattern": {"type": "string"}}, ["pattern"]),
    ("Grep", "Search file contents for a regular expression; path limits the search.",
     {"pattern": {"type": "string"}, "path": {"type": "string"}}, ["pattern"]),
]
TOOL_SPECS = [{"type": "function", "function": {
    "name": n, "description": d,
    "parameters": {"type": "object", "properties": p, "required": r}}}
    for n, d, p, r in TOOLS]
NORMALISED = {"Bash": "bash", "Read": "read", "Write": "write", "Edit": "edit",
              "Glob": "glob", "Grep": "grep"}


class ToolError(Exception):
    """A tool call the loop refuses; its message is the tool's result."""


def emit(kind: str, *, id: str = "", tool: str = "", input: dict | None = None,
         text: str = "") -> None:
    print(json.dumps({"kind": kind, "id": id, "tool": tool, "input": input or {},
                      "text": text}), flush=True)


def cap(text: str) -> str:
    if len(text) <= OUTPUT_CAP:
        return text
    return text[:OUTPUT_CAP] + f"\n[... {len(text) - OUTPUT_CAP} more characters]"


def inside(cwd: str, path: str) -> str:
    """``path`` resolved against ``cwd``; ToolError when it lands outside it."""
    full = os.path.realpath(os.path.join(cwd, os.path.expanduser(str(path))))
    root = os.path.realpath(cwd)
    if full != root and not full.startswith(root + os.sep):
        raise ToolError(f"{path}: outside the working directory")
    return full


def glob_regex(pattern: str) -> re.Pattern:
    """A rule's `paths` glob as a regex: ** crosses directories, * does not."""
    out, i = [], 0
    while i < len(pattern):
        if pattern.startswith("**/", i):
            out.append("(?:.*/)?")
            i += 3
        elif pattern.startswith("**", i):
            out.append(".*")
            i += 2
        elif pattern[i] == "*":
            out.append("[^/]*")
            i += 1
        elif pattern[i] == "?":
            out.append("[^/]")
            i += 1
        else:
            out.append(re.escape(pattern[i]))
            i += 1
    return re.compile("".join(out) + r"\Z")


def load_rules(rules_dir: str | None) -> list[tuple[str, list[re.Pattern], str]]:
    """(name, path patterns, body) for each rule file with a `paths` list."""
    rules: list = []
    if not rules_dir or not os.path.isdir(rules_dir):
        return rules
    for path in sorted(globmod.glob(os.path.join(rules_dir, "**", "*.md"), recursive=True)):
        with open(path, encoding="utf-8", errors="replace") as fh:
            text = fh.read()
        m = re.match(r"---\n(.*?)\n---\n?(.*)\Z", text, re.S)
        if not m:
            continue
        globs = re.findall(r'^\s*-\s*"?([^"\n]+?)"?\s*$', m.group(1), re.M)
        if globs:
            rules.append((path, [glob_regex(g) for g in globs], m.group(2).strip()))
    return rules


def instructions(cwd: str) -> str:
    """AGENTS.md and CLAUDE.md at the root, each read once, as an agent loads them."""
    seen, parts = set(), []
    for name in ("AGENTS.md", "CLAUDE.md"):
        path = os.path.join(cwd, name)
        if not os.path.isfile(path):
            continue
        real = os.path.realpath(path)
        if real in seen:
            continue
        seen.add(real)
        with open(path, encoding="utf-8", errors="replace") as fh:
            parts.append(f"# {name}\n\n{fh.read().strip()}")
    return "\n\n".join(parts)


class Loop:
    def __init__(self, a, key: str):
        self.a, self.key = a, key
        self.cwd = os.getcwd()
        self.rules = load_rules(a.rules_dir)
        self.delivered: set[str] = set()
        self.raw = open(os.path.join(a.logs, "api-raw.jsonl"), "a", encoding="utf-8")

    # -- the API -----------------------------------------------------------
    def complete(self, messages: list) -> dict:
        body = {"model": self.a.model, "messages": messages, "tools": TOOL_SPECS}
        if self.a.effort:
            body["reasoning_effort"] = self.a.effort
        data = json.dumps(body).encode()
        url = self.a.base_url.rstrip("/") + "/chat/completions"
        last = ""
        for attempt in range(RETRIES + 1):
            req = urllib.request.Request(url, data=data, method="POST", headers={
                "Content-Type": "application/json", "Authorization": f"Bearer {self.key}"})
            try:
                with urllib.request.urlopen(req, timeout=REQUEST_TIMEOUT) as resp:
                    reply = json.loads(resp.read().decode("utf-8"))
                self.raw.write(json.dumps(reply) + "\n")
                self.raw.flush()
                return reply
            except urllib.error.HTTPError as exc:
                last = f"HTTP {exc.code}: {exc.read()[:500].decode('utf-8', 'replace')}"
                if exc.code != 429 and exc.code < 500:
                    break
            except (urllib.error.URLError, TimeoutError, ValueError) as exc:
                last = f"{type(exc).__name__}: {exc}"
            if attempt < RETRIES:
                time.sleep(self.a.backoff * 2 ** attempt)
        raise RuntimeError(last)

    # -- delivery ------------------------------------------------------------
    def hook(self, payload: dict) -> str:
        """`reg hook` on a Claude-shaped payload: its additionalContext, or ""."""
        if not self.a.hook:
            return ""
        payload = dict(payload, cwd=self.cwd, session_id="api")
        try:
            out = subprocess.run(self.a.hook, shell=True, input=json.dumps(payload),
                                 cwd=self.cwd, capture_output=True, text=True,
                                 timeout=60).stdout
        except (OSError, subprocess.SubprocessError) as exc:  # @reg 0545
            print(f"hook failed: {exc}", file=sys.stderr)
            return ""
        with open(os.path.join(self.a.logs, "hook-out.log"), "a", encoding="utf-8") as fh:
            fh.write(out)
        try:
            spec = json.loads(out).get("hookSpecificOutput") or {}
        except (ValueError, AttributeError):  # @reg 0545
            return ""
        return str(spec.get("additionalContext") or "")

    def rules_for(self, full: str) -> str:
        rel = os.path.relpath(full, self.cwd)
        bodies = []
        for name, pats, body in self.rules:
            if name not in self.delivered and any(p.match(rel) for p in pats):
                self.delivered.add(name)
                bodies.append(body)
        return "\n\n".join(bodies)

    # -- the tools -----------------------------------------------------------
    def run_tool(self, name: str, args: dict) -> tuple[str, str]:
        """(result, context delivered with it)."""
        if name == "Bash":
            try:
                p = subprocess.run(["bash", "-c", str(args.get("command", ""))],
                                   cwd=self.cwd, capture_output=True, text=True,
                                   timeout=BASH_TIMEOUT, stdin=subprocess.DEVNULL)
                out = p.stdout + p.stderr + (f"\n[exit {p.returncode}]" if p.returncode else "")
            except subprocess.TimeoutExpired:
                out = f"[timed out after {BASH_TIMEOUT}s]"
            return cap(out), ""
        if name in ("Read", "Write", "Edit"):
            full = inside(self.cwd, args.get("file_path", ""))
            if name == "Read":
                try:
                    with open(full, encoding="utf-8", errors="replace") as fh:
                        lines = fh.read().splitlines()
                except OSError as exc:
                    raise ToolError(str(exc)) from None
                start = max(int(args.get("offset") or 1), 1)
                limit = int(args.get("limit") or READ_LIMIT)
                out = "\n".join(f"{i:6}\t{ln}" for i, ln in
                                enumerate(lines[start - 1:start - 1 + limit], start))
                return cap(out), self.rules_for(full)
            if name == "Write":
                os.makedirs(os.path.dirname(full), exist_ok=True)
                with open(full, "w", encoding="utf-8") as fh:
                    fh.write(str(args.get("content", "")))
                result = f"wrote {os.path.relpath(full, self.cwd)}"
            else:
                try:
                    with open(full, encoding="utf-8") as fh:
                        text = fh.read()
                except OSError as exc:
                    raise ToolError(str(exc)) from None
                old, new = str(args.get("old_string", "")), str(args.get("new_string", ""))
                n = text.count(old) if old else 0
                if n == 0:
                    raise ToolError("old_string not found")
                if n > 1 and not args.get("replace_all"):
                    raise ToolError(f"old_string occurs {n} times; give more context "
                                    f"or set replace_all")
                with open(full, "w", encoding="utf-8") as fh:
                    fh.write(text.replace(old, new) if args.get("replace_all")
                             else text.replace(old, new, 1))
                result = f"edited {os.path.relpath(full, self.cwd)}"
            ctx = [c for c in (self.rules_for(full), self.hook({
                "hook_event_name": "PostToolUse", "tool_name": name,
                "tool_input": {"file_path": full}})) if c]
            return result, "\n\n".join(ctx)
        if name == "Glob":
            pattern = str(args.get("pattern", ""))
            if os.path.isabs(pattern) or ".." in pattern.split("/"):
                raise ToolError(f"{pattern}: outside the working directory")
            hits = sorted(globmod.glob(pattern, root_dir=self.cwd, recursive=True))
            hits = [h for h in hits if not h.startswith(".git/")]
            return cap("\n".join(hits[:1000]) or "no matches"), ""
        if name == "Grep":
            try:
                rx = re.compile(str(args.get("pattern", "")))
            except re.error as exc:
                raise ToolError(f"bad pattern: {exc}") from None
            top = inside(self.cwd, args.get("path") or ".")
            files = [top] if os.path.isfile(top) else []
            for r, ds, fs in os.walk(top):
                ds[:] = [d for d in ds if d != ".git"]
                files += [os.path.join(r, f) for f in fs]
            out = []
            for path in sorted(files):
                try:
                    with open(path, encoding="utf-8", errors="strict") as fh:
                        for i, ln in enumerate(fh, 1):
                            if rx.search(ln):
                                out.append(f"{os.path.relpath(path, self.cwd)}:{i}:{ln.rstrip()}")
                except (OSError, UnicodeDecodeError):  # @reg 0546
                    continue
            return cap("\n".join(out) or "no matches"), ""
        raise ToolError(f"no tool named {name}")

    # -- the loop ------------------------------------------------------------
    def run(self) -> int:
        system = SYSTEM.format(cwd=self.cwd)
        loaded = instructions(self.cwd)
        if loaded:
            system += "\n\n" + loaded
        messages: list = [{"role": "system", "content": system}]
        prompt_ctx = self.hook({"hook_event_name": "UserPromptSubmit", "prompt": self.a.prompt})
        if prompt_ctx:
            emit("context", text=prompt_ctx)
            messages.append({"role": "system", "content": prompt_ctx})
        messages.append({"role": "user", "content": self.a.prompt})
        for _turn in range(self.a.max_turns):
            try:
                reply = self.complete(messages)
                msg = reply["choices"][0]["message"]
            except (RuntimeError, KeyError, IndexError, TypeError) as exc:
                print(f"api error: {exc}", file=sys.stderr)
                return EXIT_API_ERROR
            if msg.get("content"):
                emit("text", text=str(msg["content"]))
            calls = msg.get("tool_calls") or []
            messages.append({k: v for k, v in msg.items()
                             if k in ("role", "content", "tool_calls")} | {"role": "assistant"})
            if not calls:
                return 0
            for call in calls:
                cid = str(call.get("id", ""))
                fn = call.get("function") or {}
                name = str(fn.get("name", ""))
                try:
                    args = json.loads(fn.get("arguments") or "{}")
                    args = args if isinstance(args, dict) else {}
                except ValueError:
                    args = {}
                norm: dict = {"raw": args}
                if "command" in args:
                    norm["command"] = str(args["command"])
                if "file_path" in args:
                    norm["path"] = str(args["file_path"])
                if "pattern" in args:
                    norm["pattern"] = str(args["pattern"])
                emit("tool_use", id=cid, tool=NORMALISED.get(name, "other"), input=norm)
                try:
                    result, ctx = self.run_tool(name, args)
                except ToolError as exc:
                    result, ctx = f"error: {exc}", ""
                emit("tool_result", id=cid, text=result)
                content = result
                if ctx:
                    emit("context", text=ctx)
                    content += "\n\n" + ctx
                messages.append({"role": "tool", "tool_call_id": cid, "content": content})
        print(f"max turns reached ({self.a.max_turns})", file=sys.stderr)
        return EXIT_MAX_TURNS


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(prog="api_loop")
    p.add_argument("--base-url", required=True)
    p.add_argument("--model", required=True)
    p.add_argument("--logs", required=True)
    p.add_argument("--api-key-env", default="OPENAI_API_KEY")
    p.add_argument("--effort")
    p.add_argument("--max-turns", type=int, default=50)
    p.add_argument("--hook")
    p.add_argument("--rules-dir")
    p.add_argument("--backoff", type=float, default=2.0, help=argparse.SUPPRESS)
    p.add_argument("prompt")
    a = p.parse_args(argv)
    # Read once, then gone from the environment every tool inherits.
    key = os.environ.pop(a.api_key_env, "")
    return Loop(a, key).run()


if __name__ == "__main__":
    sys.exit(main())
