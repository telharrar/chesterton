---
id: ADR-0471
kind: decision
title: tool flags checks an invocation against the newest finished capture, never the installed version
disposition: accepted
reason: tool flags must work where the tool is absent -- a CI runner, a colleague's laptop, a container -- and give the same answer for the same tree on every machine. The newest capture is the one contract available everywhere; the installed version is not.
reopen_when: _tool_flag_findings, or the scan pass that shares it, chooses the capture to compare against by probing or resolving the installed tool.
affects:
  - reg.py
symbols:
  - reg.py::_tool_flag_findings
created: 2026-09-27
---

Moved here from the `_tool_flag_findings` docstring in `reg.py` on 2026-09-27.

The comparison is against the newest finished capture (`tools.finished_captures`, which gates `newest_capture` by `is_captured`, ADR-0117), not against the installed version, and that is a decision rather than a shortcut. There is no installed version to probe on a machine that lacks the tool, and preferring it where it exists would make the same tree report differently on two machines, for an advisory check whose value is that its output is comparable over time.

The cost: a machine running something older than the newest capture is checked against help it has not got. That direction over-reports, and an `@reg` marker retires a verified false positive.
