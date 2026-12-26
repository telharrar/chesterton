---
id: TODO-0587
kind: deferred
title: No test pins that the MCP server never runs a record's check or a declared tool
disposition: done
reason: The MCP suite calls all four tools with a marker check and a logging declared tool. Positive controls prove both markers work before the read-only session.
reopen_when: An MCP tool runs a record's check or a declared tool, or tests/test_reg_mcp.sh stops calling every tool with both markers in place.
affects:
  - reglib/mcp_server.py
  - tests/test_reg_mcp.sh
created: 2026-12-14
updated: 2026-12-26
---

## Closed 2026-12-15

tests/test_reg_mcp.sh enables verify and adds a record whose check touches a marker and a declared tool that logs each run. reg verify and capture prove both markers work; the session then calls all four tools, including on the checked file, and neither marker exists afterwards.
