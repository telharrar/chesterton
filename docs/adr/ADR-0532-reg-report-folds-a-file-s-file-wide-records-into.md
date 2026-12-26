---
id: ADR-0532
kind: decision
title: reg report folds a file's file-wide records into one collapsed block past three, and never folds an open record
disposition: accepted
reason: "A one-line edit to reg.py listed 33 records in 25,000 characters, 32 about the whole file, burying the one about the edited function: ADR-0529's noise condition. Records naming a touched function, and open records, stay inline; the file-wide rest fold, each still detailed inside, none dropped. Three or fewer stay inline, where folding hides more than it saves."
reopen_when: A record about the changed lines, or an open record, lands inside the fold; a folded record is missing from it; or reviewers still report the comment as noise with the fold in place.
check: bash tests/check-suite.sh tests/test_reg_report.sh
affects:
  - reglib/report.py
  - tests/test_reg_report.sh
  - reg.py
symbols:
  - reg.py::cmd_report
created: 2026-11-22
updated: 2026-12-26
---

Built 2026-11-22, after the live PR check (PR #1, closed unmerged). With the fold, the same change renders ADR-0529 inline and folds the other 32: 20,083 characters, one record to read first.
