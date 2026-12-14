---
id: TODO-0585
kind: deferred
title: No test pins that the hook for one file leaves out another file's records
disposition: open
reason: The hook's output reaches agent transcripts, so a record about an unrelated file there is disclosure. test_reg_paths.sh pins it for query --file, and the hook suites test narrowing within one file, but none asserts that file B's record is absent from a hook call about file A.
reopen_when: Closed when a hook suite anchors records to two files, edits one, and asserts the other's record id is absent from the output.
affects:
  - reg.py
symbols:
  - reg.py::cmd_hook
  - reg.py::_hook_paths
created: 2026-12-14
---

TODO: what is missing, what it blocks, what closing it takes.
