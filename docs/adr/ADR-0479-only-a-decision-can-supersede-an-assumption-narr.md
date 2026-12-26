---
id: ADR-0479
kind: decision
title: Only a decision can supersede; an assumption narrowed by new evidence is narrowed in place and linked by citation
disposition: accepted
reason: "Supersession is one choice replacing another. An assumption is not replaced by choice: it is tested, and its disposition and reopen_when are that lifecycle. A narrowed assumption gets a narrower reopen_when and a body section saying what changed, and the citation between the two records is what reg refs shows."
reopen_when: reg refs stops listing body citations, so a narrowing linked only by citation becomes invisible, or a non-decision kind gains a choice-shaped lifecycle that needs a successor.
check: bash tests/check-suite.sh tests/test_reg_refs.sh
affects:
  - reglib/record.py
  - reglib/lint.py
symbols:
  - reglib/record.py::supersede
created: 2026-09-27
updated: 2026-12-26
---

Closes TODO-0475 as by design. The instance that raised it: ASMP-0462 narrowed ASMP-0120 to one command segment. When the narrowing leaves the older record's title false, the remedy is a new record (see the decision on titles), not a supersession.
