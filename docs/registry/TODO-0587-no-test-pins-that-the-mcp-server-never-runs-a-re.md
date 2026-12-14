---
id: TODO-0587
kind: deferred
title: No test pins that the MCP server never runs a record's check or a declared tool
disposition: done
reason: The MCP tools are what an agent can call unprompted. tests/test_reg_mcp.sh asserts each tool is marked read-only and that a session wrote nothing in the repository, but not that no check or declared tool runs.
reopen_when: An MCP tool runs a record's check or a declared tool, or tests/test_reg_mcp.sh stops calling every tool with both markers in place.
affects:
  - reglib/mcp_server.py
  - tests/test_reg_mcp.sh
created: 2026-12-14
updated: 2026-12-15
---

## Closed 2026-12-15

tests/test_reg_mcp.sh enables verify and adds a record whose check touches a marker and a declared tool that logs each run. reg verify and capture prove both markers work; the session then calls all four tools, including on the checked file, and neither marker exists afterwards.
