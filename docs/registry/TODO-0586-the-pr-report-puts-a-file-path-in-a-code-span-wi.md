---
id: TODO-0586
kind: deferred
title: The PR report puts a file path in a code span without escaping it
disposition: done
reason: "report.py writes each governed file's heading as ### followed by the path in backticks, unescaped, while the deleted-file note escapes the same path with _cell. A path in a pull request is the author's to choose, so a backtick or < in it can break out of the span in the comment the action posts."
reopen_when: A file path or symbol from the change reaches the report inside a plain single-backtick span, or other pull-request text reaches it without _code or _cell.
affects:
  - reglib/report.py
  - tests/test_reg_report.sh
created: 2026-12-14
updated: 2026-12-15
---

Found mapping section 3 of the 2026-12-13 security brief to tests. tests/test_reg_report.sh:110 pins the escaping of a reason; titles go through the same _cell untested by name, and nothing tests a hostile path.

## Closed 2026-12-15

report.py `_code` writes a path or symbol as one CommonMark code span: the fence is one backtick longer than the longest run inside, padded when the text touches a backtick or a space at either end, with line breaks turned into spaces. The file heading and the unrecorded-fallback line use it. Inside a span `<` is literal, so no HTML. tests/test_reg_report.sh commits `src/a`b<img src=x>.py` and checks both lines, plus the padding and line-break cases.
