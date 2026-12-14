---
id: TODO-0586
kind: deferred
title: The PR report puts a file path in a code span without escaping it
disposition: open
reason: "report.py writes each governed file's heading as ### followed by the path in backticks, unescaped, while the deleted-file note escapes the same path with _cell. A path in a pull request is the author's to choose, so a backtick or < in it can break out of the span in the comment the action posts."
reopen_when: Closed when the heading escapes the path like every other PR-controlled string there, with a test in tests/test_reg_report.sh using a file name holding a backtick and <.
affects:
  - reglib/report.py
created: 2026-12-14
---

Found mapping section 3 of the 2026-12-13 security brief to tests. tests/test_reg_report.sh:110 pins the escaping of a reason; titles go through the same _cell untested by name, and nothing tests a hostile path.
