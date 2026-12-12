"""`reg mcp`: the registry as read-only MCP tools, over stdio (ADR-0527).

The hook pushes records into an agent that runs hooks. An agent that does not
-- Cursor, Claude Desktop, Gemini CLI, opencode -- can still ask, and this is
what it asks: the same answers `reg query --file`, `reg show`, `reg query` and
`reg suggest` give as JSON, served by the official MCP SDK.

Every tool runs the CLI's own command function in-process and returns what it
printed, so a tool cannot drift from the command it stands for. The one
addition is `records_for_file`'s line range, which narrows by symbol exactly
as the hook does (ADR-0524) and names what it narrowed out.

Nothing here writes. Recording a fact stays `reg new` and `reg set`, run by
someone who can give its reason (ADR-0525).

This module imports the SDK at load, and nothing in reg imports this module
except `reg mcp`, so a missing SDK costs that one command and nothing else.
"""
from __future__ import annotations

import contextlib
import io
import json
import os
import threading
from typing import Any

from mcp.server.mcpserver import MCPServer
from mcp.server.mcpserver.exceptions import ToolError
from mcp_types import ToolAnnotations

INSTRUCTIONS = """\
This repository keeps a decision registry: one Markdown record per durable \
fact -- a fallback, an assumption, a decision, deferred work -- anchored to the \
files and functions it governs. Before changing a file, call records_for_file \
with its path (and the lines you will change, when you know them) and read \
what comes back: each record says what was decided, why, and what would \
reopen it. A record is the reason the code looks the way it does; do not undo \
it without saying so. These tools only read. To record a new fact, or after \
adding a fallback suggest_records reports, give the user the drafted `reg new` \
command with its placeholders filled in."""

_READ_ONLY = ToolAnnotations(readOnlyHint=True, destructiveHint=False,
                             idempotentHint=True, openWorldHint=False)


class _Runner:
    """Runs one reg command function in-process and returns what it printed.

    The lock is the process's: redirect_stdout swaps the interpreter-wide
    sys.stdout, and two calls on two worker threads would each capture the
    other's output.
    """

    def __init__(self, reg: Any, root: str):
        self.reg, self.root = reg, root
        self._lock = threading.Lock()

    def run(self, argv: list[str]) -> tuple[int, str, str]:
        out, err = io.StringIO(), io.StringIO()
        with self._lock, contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                args = self.reg.build_parser().parse_args(argv)
            except SystemExit:
                # argparse has already written its usage line to err.
                return 2, out.getvalue(), err.getvalue()
            args.root = self.root
            try:
                rc = args.func(args)
            except Exception as exc:  # noqa: BLE001 -- the model gets the message
                # The CLI's main() turns these into one-line errors; a tool
                # call does the same through ToolError rather than a crash.
                raise ToolError(f"{type(exc).__name__}: {exc}") from exc
        return rc, out.getvalue(), err.getvalue()

    def json(self, argv: list[str]) -> tuple[Any, list[str]]:
        """The command's JSON output and its stderr notes, or a ToolError."""
        rc, out, err = self.run(argv)
        notes = [line for line in err.splitlines() if line.strip()]
        if rc != 0:
            raise ToolError("; ".join(notes) or f"reg {argv[0]} exited {rc}")
        try:
            return json.loads(out), notes
        except ValueError as exc:
            raise ToolError(f"reg {argv[0]} printed no JSON: {out[:200]!r}") from exc


def _brief(rec) -> dict:
    return {"id": rec.id, "title": rec.title, "disposition": rec.disposition,
            "symbols": list(rec.symbols)}


def build_server(reg: Any, root: str) -> MCPServer:
    """The server for the registry at ``root``. ``reg`` is the reg module
    itself, passed in rather than imported: run as ``python reg.py`` it is
    ``__main__``, and a second import would be a second copy."""
    runner = _Runner(reg, root)
    server = MCPServer("chesterton", title="Chesterton decision registry",
                       instructions=INSTRUCTIONS, version=reg.__version__)

    @server.tool(annotations=_READ_ONLY)
    def records_for_file(path: str, start_line: int | None = None,
                         end_line: int | None = None) -> dict:
        """Every record governing a file, a directory or a quoted glob, of every
        kind, open ones first. Give start_line (and end_line) to narrow a file
        to the records about the code on those lines, the way the edit hook
        does: a record naming a function is kept only when the lines overlap
        it. The ones narrowed out are still listed, under `elsewhere`, by id and
        title. Paths are relative to the repository root, or absolute."""
        records, notes = runner.json(["query", "--file", path, "--json"])
        result = {"path": path, "records": records, "elsewhere": [], "notes": notes}
        if start_line is None:
            if end_line is not None:
                raise ToolError("end_line needs a start_line")
            return result
        end = start_line if end_line is None else end_line
        if start_line < 1 or end < start_line:
            raise ToolError(f"lines {start_line}-{end}: not a range of lines (1-based, "
                            "start <= end)")
        st = reg.store_mod.Store(root).load()
        rel = reg.anchors.repo_rel(root, path)
        if rel is None or not os.path.isfile(os.path.join(root, rel)):
            raise ToolError(f"{path}: a line range needs one existing file in this "
                            "repository")
        _touched, elsewhere = st.narrow_to_lines(st.for_path(rel), rel, [(start_line, end)])
        gone = {r.id for r in elsewhere}
        result["records"] = [r for r in records if r.get("id") not in gone]
        result["elsewhere"] = [_brief(r) for r in elsewhere]
        result["lines"] = [start_line, end]
        return result

    @server.tool(annotations=_READ_ONLY)
    def show_record(id: str) -> dict:  # noqa: A002 -- the name the model sees
        """One record whole: every header field and its body. Takes FLBK-0008 or
        a bare 0008; `records` holds more than one only when records share the
        number. A removed record answers with its tombstone."""
        records, notes = runner.json(["show", id, "--json"])
        return {"records": records, "notes": notes}

    @server.tool(annotations=_READ_ONLY)
    def search_records(text: str | None = None, kind: list[str] | None = None,
                       open_only: bool = False, limit: int = 50) -> dict:
        """Find records across the registry. text matches the id, title, reason,
        reopen condition or body, case-insensitively; kind filters by kind or
        prefix (fallback, FLBK, ADR, ...); open_only keeps records still needing
        a decision. Filters combine. At most `limit` records come back, and
        `notes` says when more matched."""
        argv = ["query", "--json", "--limit", str(limit)]
        if text:
            argv += ["--grep", text]
        for k in kind or []:
            argv += ["--kind", k]
        if open_only:
            argv.append("--open")
        records, notes = runner.json(argv)
        return {"records": records, "notes": notes}

    @server.tool(annotations=_READ_ONLY)
    def suggest_records(paths: list[str] | None = None) -> dict:
        """Fallback-shaped code (an except that returns a default, `|| true`, a
        missing value turned into zero) that no record or `@reg` marker covers, in the files or
        directories given (default: the whole repository). Each draft is the
        `reg new` command that would record it, with the reason left as a
        placeholder only its author can fill. Writes nothing."""
        drafts, notes = runner.json(["suggest", "--json", *(paths or [])])
        drafts["notes"] = notes
        return drafts

    return server


def serve(reg: Any, root: str) -> int:
    # Relative paths in a tool call mean the repository's, whatever directory
    # the client started this server in.
    os.chdir(root)
    build_server(reg, root).run("stdio")
    return 0
