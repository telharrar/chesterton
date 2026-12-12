---
id: ADR-0117
kind: decision
title: A capture is finished when its meta sidecar exists, never when its directory does
disposition: accepted
reopen_when: A consumer reads newest_capture without is_captured.
affects:
  - reglib/tools.py
  - reg.py
  - tests/test_reg_tools.sh
  - tests/test_reg_tools_scan.sh
symbols:
  - reglib/tools.py::is_captured
  - reg.py::_tool_flag_findings
  - reglib/tools.py::newest_capture
  - reglib/tools.py::finished_captures
created: 2026-08-30
updated: 2026-11-22
---

"Is this captured?" has two possible predicates and only one of them is honest. The directory
existing is not it: `capture()` writes the `meta` sidecar **last**, so a run killed between the
first `.txt` and the meta (SIGKILL, a full disk, a Ctrl-C) leaves a directory holding some of the
help and no marker. `newest_capture` answers "what directory is on disk"; `is_captured` answers
"is that capture complete", and every consumer must ask the second.

A half-capture is worse than none in both consumers:

  * the **hook** advertises a path an agent will read. Half a help text reads as an answer, and
    the flag missing from it looks invented.
  * **`tool flags`** reports every flag documented past the point the run died as unknown, a
    false positive in the one command whose value is that it does not cry wolf.

A tool whose newest directory is half-written falls back to **no basis at all**, not to the older
complete capture: "the newest capture is broken" is a fact the operator should fix, not one to
route around silently.

SIGKILL runs no cleanup handler, which is why the marker has to be a written artefact rather than
a handler's responsibility. The rules that keep a version directory finished or absent are in the
`capture()` docstring and comments in `reglib/tools.py`.
