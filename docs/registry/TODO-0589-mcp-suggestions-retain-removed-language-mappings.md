---
id: TODO-0589
kind: deferred
title: MCP suggestions retain removed language mappings across requests
disposition: open
affects:
  - reglib/langset.py
  - reglib/store.py
  - reglib/mcp_server.py
  - tests/test_reg_mcp.sh
symbols:
  - reglib/langset.py::apply_config
  - reglib/mcp_server.py::build_server
created: 2026-12-26
---

ADR-0275 assumed a single configuration per process. The server in ADR-0527 keeps one root, but each request reads its configuration again. apply_config updates shared tables without removing old entries.

Reproduced with two calls to the suggest command function in one interpreter. Map .zzz to python with langset_ext and scan sample.zzz containing x = val or 0. Remove the mapping and repeat. The second call still scans one file. A fresh CLI scans zero.

Close when a running server agrees with a fresh CLI after a mapping is removed or replaced. Cover extensions, filenames, shebangs and comment openers, including restoration of shipped defaults.
