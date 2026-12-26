---
id: TODO-0586
kind: deferred
title: The PR report puts a file path in a code span without escaping it
disposition: done
reason: The report fences paths and symbols according to their longest backtick run. Tests cover hostile paths in headings and fallback lines, padding and line breaks.
reopen_when: A file path or symbol from the change reaches the report inside a plain single-backtick span, or other pull-request text reaches it without _code or _cell.
affects:
  - reglib/report.py
  - tests/test_reg_report.sh
created: 2026-12-14
updated: 2026-12-26
---

## Closed 2026-12-15

report.py `_code` writes a path or symbol as one CommonMark code span: the fence is one backtick longer than the longest run inside, padded when the text touches a backtick or a space at either end, with line breaks turned into spaces. The file heading and the unrecorded-fallback line use it. Inside a span `<` is literal, so no HTML. tests/test_reg_report.sh commits `src/a`b<img src=x>.py` and checks both lines, plus the padding and line-break cases.
