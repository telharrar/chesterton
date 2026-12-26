---
id: FLBK-0526
kind: fallback
title: Before Python 3.12 a Python file with over 50,000 operator characters is not parsed; its symbols go unverified and unnarrowed
disposition: accepted
reason: "ast.parse before 3.12 has no C-stack guard: a 180,000-deep 1+1+... segfaults 3.8 and 3.10, which no except catches, so the hook would end without delivering any record. Depth is bounded by the operators that build it, and the largest file here has about 13,000. Unparsed means the safe side: the whole file is delivered and lint says not verified."
reopen_when: A real Python file over the cap loses narrowing or anchor checks on an older Python, or a file under it still crashes the parser.
check: bash tests/check-suite.sh tests/test_reg_hook_symbols.sh
affects:
  - reglib/anchors.py
symbols:
  - reglib/anchors.py::_python_tree
created: 2026-11-22
updated: 2026-12-26
---

**Unknown becomes:** an unparsed file. Its symbols are neither verified nor used to narrow delivery.

**Blast radius:** Python files over 50,000 operator characters, on Python 3.10 and 3.11 only. Such a file gets all its records rather than the ones naming the edited symbol, and lint reports its symbol anchors as not verified. tests/test_reg_hook_symbols.sh pins the cap.
