---
id: ADR-0527
kind: decision
title: reg mcp serves the registry as four read-only MCP tools through the official SDK, an opt-in extra that only reg mcp imports
disposition: accepted
reason: An agent that runs no hooks (Cursor, Claude Desktop, Gemini CLI, opencode) got records only from rendered rules files; MCP lets it ask. The official SDK keeps the protocol right but is ~15 packages, so it is an extra and hooks, pre-commit and cron install nothing. The tools reuse read-only CLI commands in process. Shared state can outlive a request (TODO-0589).
reopen_when: A tool diverges from its CLI command beyond the known mapping issue in TODO-0589, a client needs a write tool, or another command imports the SDK.
check: "! bash tests/test_reg_mcp.sh"
affects:
  - reglib/mcp_server.py
  - reg.py
  - pyproject.toml
  - tests/test_reg_mcp.sh
  - tests/_mcp_client.py
symbols:
  - reg.py::cmd_mcp
  - reglib/mcp_server.py::build_server
created: 2026-11-22
updated: 2026-12-26
---

Measured 2026-11-22 against mcp 2.3.0 on Python 3.10.

Alternatives considered: a stdlib JSON-RPC server, which kept 3.8 but owned the protocol; and shelling out to the CLI per call, which re-parses text and starts a process per call. The maintainer chose the SDK and a 3.10 floor (ADR-0528).

The SDK diverts fd 1 to stderr while it owns the wire, so a stray print cannot corrupt the stream. Output is captured with redirect_stdout under one lock, because that swap is interpreter-wide.

A list return is sent as one content block per item, so every tool returns an object.
