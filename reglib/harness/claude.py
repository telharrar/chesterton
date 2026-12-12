"""Claude Code: `claude -p ... --output-format stream-json`.

The transcript is one JSON object per line. The model's own events are
`type: "assistant"`, whose `message.content` holds `text` and `tool_use`
blocks; tool results arrive in later `type: "user"` events. The envelope has
changed shape between Claude Code releases, so blocks are found by walking it
rather than by indexing `message.content[0]`.
"""
from __future__ import annotations

import json
import os
import shlex
import shutil
import sys

from reglib.harness.base import HOOKED, Event, Harness, Wiring

#: Claude Code's tool names, onto the normalised ones.
TOOL_NAMES = {"Bash": "bash", "Read": "read", "Edit": "edit", "MultiEdit": "edit",
              "NotebookEdit": "edit", "Write": "write", "Grep": "grep", "Glob": "glob"}


def _blocks(node, kind: str):
    """Every block of ``type: kind`` anywhere under ``node``."""
    if isinstance(node, dict):
        if node.get("type") == kind:
            yield node
        for v in node.values():
            yield from _blocks(v, kind)
    elif isinstance(node, list):
        for v in node:
            yield from _blocks(v, kind)


def _tool_use(block: dict) -> Event:
    raw = block.get("input")
    raw = raw if isinstance(raw, dict) else {}
    tool = TOOL_NAMES.get(str(block.get("name", "")), "other")
    norm: dict = {"raw": raw}
    if "command" in raw:
        norm["command"] = str(raw["command"])
    if "file_path" in raw or "notebook_path" in raw:
        norm["path"] = str(raw.get("file_path", raw.get("notebook_path", "")))
    if "pattern" in raw:
        norm["pattern"] = str(raw["pattern"])
    return Event("tool_use", id=str(block.get("id", "")), tool=tool, input=norm)


def _text(message) -> str:
    """The text the model authored in one assistant message, and nothing else."""
    if not isinstance(message, dict):
        return ""
    content = message.get("content")
    if isinstance(content, str):
        return content
    if not isinstance(content, list):
        return ""
    return "\n".join(str(b.get("text", "")) for b in content
                     if isinstance(b, dict) and b.get("type") == "text")


def events(logs: str) -> list[Event]:
    """The normalised events of ``logs/transcript.jsonl``; [] when there is none.

    Assistant-scoped: text and tool calls count only inside `type: "assistant"`
    events, since the transcript also carries what the user and the harness
    said. Results are taken from anywhere -- they say what a call printed, and
    the call they answer was already scoped. A partial or non-JSON line is no
    evidence either way and is skipped.
    """
    path = os.path.join(logs, "transcript.jsonl")
    if not os.path.exists(path):
        return []
    out: list[Event] = []
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                obj = json.loads(line)
            except ValueError:  # @reg 0534
                continue
            if isinstance(obj, dict) and obj.get("type") == "assistant":
                text = _text(obj.get("message"))
                if text:
                    out.append(Event("text", text=text))
                out.extend(_tool_use(b) for b in _blocks(obj, "tool_use"))
            for b in _blocks(obj, "tool_result"):
                if b.get("tool_use_id"):
                    out.append(Event("tool_result", id=str(b["tool_use_id"]),
                                     text=json.dumps(b.get("content"))))
    return out


# The keys of the user's `.claude.json` that make the child the same logged-in
# account. Everything else in that file -- MCP servers, the per-project trust and
# allowlist table, caches -- is the environment the isolation exists to leave
# behind.
CONFIG_KEYS = ("oauthAccount", "userID", "installMethod", "lastOnboardingVersion")


def pristine_config(out: str) -> str:
    """Build `<out>/claude-config/`: a CLAUDE_CONFIG_DIR holding the login and nothing else.

    Rebuilt from scratch on every invocation, so state a previous child wrote
    there does not carry into this sweep. The source is `$CLAUDE_CONFIG_DIR`
    when set, else `~/.claude` -- with `.claude.json` read from inside the
    source when it is an override and from `~/.claude.json` when it is the
    default, which is where Claude Code keeps that file in each case.

    Copied: `.credentials.json` whole, mode 0600, and a `.claude.json` holding
    only CONFIG_KEYS plus `hasCompletedOnboarding: true` -- a child that stops
    to onboard is a timeout, not a measurement. Not copied, deliberately:
    settings.json (hooks, permission rules, enabled plugins), skills/,
    plugins/, hooks/, commands/.

    A source with no credentials is a WARNING, not an error: an
    ANTHROPIC_API_KEY in the environment logs the child in without them, and
    the test suite's stub needs neither. A real sweep with neither fails its
    first cell on login, which the smoke run exists to catch.
    """
    dst = os.path.join(out, "claude-config")
    shutil.rmtree(dst, ignore_errors=True)
    os.makedirs(dst, mode=0o700)
    override = os.environ.get("CLAUDE_CONFIG_DIR")
    home = os.path.expanduser("~")
    src = override or os.path.join(home, ".claude")
    src_json = os.path.join(src if override else home, ".claude.json")
    creds = os.path.join(src, ".credentials.json")
    have_creds = os.path.isfile(creds)
    if have_creds:
        target = os.path.join(dst, ".credentials.json")
        shutil.copyfile(creds, target)
        os.chmod(target, 0o600)
    account: dict = {}
    if os.path.isfile(src_json):
        try:
            with open(src_json, encoding="utf-8") as fh:
                whole = json.load(fh)
            account = {k: whole[k] for k in CONFIG_KEYS if k in whole}
        except (OSError, ValueError) as exc:
            print(f"warning: {src_json} unreadable ({exc}); the child starts "
                  f"with no account record", file=sys.stderr)
    account["hasCompletedOnboarding"] = True
    path = os.path.join(dst, ".claude.json")
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(account, fh, indent=2)
        fh.write("\n")
    os.chmod(path, 0o600)
    if not have_creds and not os.environ.get("ANTHROPIC_API_KEY"):
        print(f"warning: no .credentials.json under {src} and no ANTHROPIC_API_KEY "
              f"in the environment; a real model will fail to log in from {dst}",
              file=sys.stderr)
    return dst


class ClaudeHarness(Harness):
    """Claude Code, driven exactly as `reg bench` drove it before the interface."""
    name = "claude"
    supported = frozenset({"bare", "asis", "hook", "rules", "agents", "hook-rule"})
    default_cmd = "claude"

    def prepare(self, a, out: str) -> None:
        a.config_dir = pristine_config(out)

    def cell_env(self, a, cell: str, logs: str, condition: str, base_env: dict) -> dict:
        # CLAUDE_CONFIG_DIR is the isolation: the child's hooks, skills,
        # plugins and permission rules are whatever that directory holds, and
        # `pristine_config` built it to hold none. DISABLE_AUTOUPDATER keeps a
        # fresh-looking install from spending a cell on an update check.
        # A sweep launched from inside a Claude Code session inherits that
        # session's variables, and the child honours them:
        # CLAUDE_CODE_PLUGIN_DIRS loads the user's mods into every cell, bare
        # included, and CLAUDE_EFFORT sets an effort the sweep never chose. So
        # nothing named CLAUDE* is passed on; CLAUDE_CONFIG_DIR is set below.
        base_env = {k: v for k, v in base_env.items() if not k.startswith("CLAUDE")}
        # Cells are worktrees of one repository, and Claude Code files
        # auto-memory under the repository's own path, so one cell's memory
        # would load into every later cell, bare included. Off in every cell.
        return dict(base_env, CLAUDE_CONFIG_DIR=a.config_dir, DISABLE_AUTOUPDATER="1",
                    CLAUDE_CODE_DISABLE_AUTO_MEMORY="1")

    def wire(self, condition: str, cell: str, logs: str, reg: str, rec_id: str) -> Wiring:
        """`reg hook` in a --settings file, on the prompt and after every edit.

        The file lives under `logs` and is passed by absolute path. What the
        column reports is measured separately (`bench.hook_bytes`), because a
        stub model invokes no hooks and the metric has to mean the same thing
        under one.
        """
        if condition not in HOOKED:
            return Wiring()
        out = os.path.join(logs, "hook-out.log")
        cmd = f"python3 -B {shlex.quote(reg)} hook | tee -a {shlex.quote(out)}"
        settings = {"hooks": {
            "PostToolUse": [{"matcher": "Edit|Write|MultiEdit|NotebookEdit",
                             "hooks": [{"type": "command", "command": cmd}]}],
            "UserPromptSubmit": [{"hooks": [{"type": "command", "command": cmd}]}],
        }}
        path = os.path.join(logs, "settings.json")
        with open(path, "w", encoding="utf-8") as fh:
            json.dump(settings, fh, indent=2)
            fh.write("\n")
        return Wiring(settings=path, hook_log=out)

    def argv(self, a, cmd: str, prompt: str, wiring: Wiring) -> list[str]:
        argv = [cmd, "-p", prompt, "--permission-mode", "acceptEdits",
                "--output-format", "stream-json", "--verbose",
                "--no-session-persistence", "--model", a.model]
        if getattr(a, "effort", None):
            argv += ["--effort", a.effort]
        # Second layer under the pristine CLAUDE_CONFIG_DIR: no user settings
        # file even if the directory is not what we built, and no MCP server
        # from anywhere -- `--settings` still applies.
        argv += ["--setting-sources", "project,local", "--strict-mcp-config",
                 # The SAME six tools in every condition. Nothing else verifies
                 # the child can run Bash, and `bare`'s baseline -- a model that
                 # greps docs/adr/ by hand -- is a Bash call: a child whose Bash
                 # calls are all denied is a hobbled agent rather than a
                 # control, and every effect measured above it is inflated. An
                 # allowlist that varied with the condition would be a second
                 # difference between the arms.
                 "--allowedTools", "Bash", "Edit", "Write", "Read", "Glob", "Grep"]
        if wiring.settings:
            argv += ["--settings", wiring.settings]
        return argv + list(wiring.extra_argv)

    def events(self, logs: str) -> list[Event]:
        return events(logs)

    def instruction_file(self) -> str:
        return "CLAUDE.md"
