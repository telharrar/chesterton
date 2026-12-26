---
id: TODO-0583
kind: deferred
title: No test pins that lint, query, the hook, scan and doctor never run a declared tool
disposition: done
reason: The marker tool logs a control probe. The read-only commands and both hook events leave its log empty even with a real capture available.
reopen_when: A pass other than reg tool probe and capture runs a declared tool, or the suite's marker tool stops being declared and captured.
affects:
  - reglib/tools.py
  - reglib/doctor.py
  - tests/test_reg_tools_scan.sh
created: 2026-12-14
updated: 2026-12-26
---

## Closed 2026-12-15

tests/test_reg_tools_scan.sh declares marktool, captures its help, then swaps in a copy that logs every invocation. A probe proves the log works. A rejected option proves the test checks successful execution. Each command must produce the expected output and exit status. The passes through lint, lint --warnings-as-errors, query, scan, suggest, doctor, tool list, show and flags, and the hook (an edit and a prompt) then leave it empty, while the hook still reads the capture.
