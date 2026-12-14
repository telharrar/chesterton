---
id: TODO-0583
kind: deferred
title: No test pins that lint, query, the hook, scan and doctor never run a declared tool
disposition: open
reason: Running a tool from .reg/tools is execution, and a checkout supplies its own manifest. Only reg tool probe and capture run one (tools.py _read_version, _run_help, _git_rev), but the fake tool the scan and hook suites declare logs nothing, so a path that started running it would pass every suite.
reopen_when: Closed when a suite declares a tool that writes a marker on any invocation and asserts the marker is absent after lint, query, the hook, scan and doctor.
affects:
  - reglib/tools.py
  - reglib/doctor.py
created: 2026-12-14
---

Found mapping section 3 of the 2026-12-13 security brief to tests. tests/test_reg_tool_locations.sh asserts nothing ran only for a version_cmd under tool probe and capture. reglib/doctor.py says it runs nothing; no test holds it to that.
