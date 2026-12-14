---
id: TODO-0583
kind: deferred
title: No test pins that lint, query, the hook, scan and doctor never run a declared tool
disposition: done
reason: Running a tool from .reg/tools is execution, and a checkout supplies its own manifest. Only reg tool probe and capture run one (tools.py _read_version, _run_help, _git_rev), but the fake tool the scan and hook suites declare logs nothing, so a path that started running it would pass every suite.
reopen_when: A pass other than reg tool probe and capture runs a declared tool, or the suite's marker tool stops being declared and captured.
affects:
  - reglib/tools.py
  - reglib/doctor.py
  - tests/test_reg_tools_scan.sh
created: 2026-12-14
updated: 2026-12-15
---

Found mapping section 3 of the 2026-12-13 security brief to tests. tests/test_reg_tool_locations.sh asserts nothing ran only for a version_cmd under tool probe and capture. reglib/doctor.py says it runs nothing; no test holds it to that.

## Closed 2026-12-15

tests/test_reg_tools_scan.sh declares marktool, captures its help, then swaps in a copy that logs every invocation. A probe proves the log works; lint, lint --strict, query, scan, suggest, doctor, tool list, show and flags, and the hook (an edit and a prompt) then leave it empty, while the hook still reads the capture.
