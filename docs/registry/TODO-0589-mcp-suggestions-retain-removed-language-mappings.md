---
id: TODO-0589
kind: deferred
title: MCP suggestions retain removed language mappings across requests
disposition: done
reason: Each configuration now has its own language tables. A live MCP session agrees with fresh CLI calls across overrides, replacement and removal.
reopen_when: Changing or removing language mappings causes suggestions from a running server to differ from a fresh CLI.
check: bash tests/check-suite.sh tests/test_reg_mcp.sh
affects:
  - reglib/langset.py
  - reglib/store.py
  - reglib/mcp_server.py
  - tests/test_reg_mcp.sh
symbols:
  - reglib/langset.py::apply_config
  - reglib/mcp_server.py::build_server
created: 2026-12-26
updated: 2026-12-26
---

ADR-0275 assumed a single configuration per process. The server in ADR-0527 keeps one root, but each request reads its configuration again. Before the fix, apply_config updated shared tables without removing old entries.

Reproduced with two calls to the suggest command function in one interpreter. Map .zzz to python with langset_ext and scan sample.zzz containing x = val or 0. Remove the mapping and repeat. The second call still scans one file. A fresh CLI scans zero.

The MCP regression test compares one running server with three fresh CLI runs, covering extensions, filenames, shebangs and comment openers, including restoration of shipped defaults.
