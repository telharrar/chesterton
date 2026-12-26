---
id: ADR-0525
kind: decision
title: reg drafts a missing fallback record and asks for it when an edit adds the fallback; it never writes the record
disposition: accepted
reason: reg can find a fallback and name its function, but not say why it is there; only its author can. A draft fills in what a script knows and leaves the reason as a placeholder. The hook asks right after the Edit that wrote the line, when that author is the reader, once per site per session and inside the budget. Writing drafts as unreviewed records would fill the registry with claims nobody made.
reopen_when: Agents are seen marking lines or filing placeholder reasons to silence the ask, or reg suggest gains a mode that writes records.
check: bash tests/check-suite.sh tests/test_reg_suggest.sh
affects:
  - reglib/suggest.py
  - reg.py
  - reglib/anchors.py
symbols:
  - reg.py::cmd_suggest
  - reg.py::_hook_suggest
  - reglib/anchors.py::enclosing_symbols
created: 2026-11-22
updated: 2026-12-26
---

Two callers share reglib/suggest.py: reg suggest, for code that exists, and cmd_hook, for the lines an Edit or MultiEdit placed by _hook_edit_spans. A Write, an ambiguous edit and an unreadable or unscannable file ask nothing; the ask is advisory, and asking about lines this edit did not write would ask the wrong author. Over budget the block shrinks to one line that still says the sites exist. A record already naming the enclosing function is pointed at, so the line gets a marker rather than a second record. The rejected route was writing drafts with disposition unreviewed: the 0.6 cleanup retired dozens of records that no longer guarded anything, and drafts at volume would rebuild that.
