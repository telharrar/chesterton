---
id: TODO-0585
kind: deferred
title: No test pins that the hook for one file leaves out another file's records
disposition: done
reason: The hook's output reaches agent transcripts, so a record about an unrelated file there is disclosure. test_reg_paths.sh pins it for query --file, and the hook suites test narrowing within one file, but none asserts that file B's record is absent from a hook call about file A.
reopen_when: A hook call about one file names a record anchored only to another file.
affects:
  - reg.py
  - tests/test_reg_hook_symbols.sh
symbols:
  - reg.py::cmd_hook
  - reg.py::_hook_paths
created: 2026-12-14
updated: 2026-12-15
---

## Closed 2026-12-15

tests/test_reg_hook_symbols.sh checks that an edit and a Write of src/tool.sh, and a prompt naming it, name none of the ids recorded against src/app.py or notes.txt, not even in a pointer line, and that an edit of an unrecorded file says nothing. A control shows the check finds app.py's ids in an edit of app.py.
