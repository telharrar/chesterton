---
id: TODO-0587
kind: deferred
title: No test pins that the MCP server never runs a record's check or a declared tool
disposition: open
reason: The MCP tools are what an agent can call unprompted. tests/test_reg_mcp.sh asserts each tool is marked read-only and that a session wrote nothing in the repository, but not that no check or declared tool runs.
reopen_when: Closed when tests/test_reg_mcp.sh, with verify enabled and a check and a declared tool that each write a marker, calls every MCP tool and asserts neither marker exists.
affects:
  - reglib/mcp_server.py
created: 2026-12-14
---

TODO: what is missing, what it blocks, what closing it takes.
