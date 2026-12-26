---
id: ADR-0531
kind: decision
title: reg bench's hook-rule arm is hook with the record cut mechanically to its rule, and its contrast with hook is secondary
disposition: accepted
reason: The registered design tests delivery (hook against bare), not Chesterton's claim that the reason is what stops a fix. Cutting each title at its ';' gives a rule with no wording chosen by anyone, and keeping delivery identical isolates the reason. The contrast is secondary, so the registered criterion stays as registered.
reopen_when: A task title is added without a '<rule>; <why>' form, a hook-rule cell delivers a reason, or a sweep's reason band is used to change the primary band.
check: bash tests/check-suite.sh tests/test_reg_behaviour_bench.sh
affects:
  - reglib/bench.py
  - bench/PREREGISTRATION.md
  - tests/test_reg_behaviour_bench.sh
symbols:
  - reglib/bench.py::rule_of
  - reglib/bench.py::reason_contrast
created: 2026-11-22
updated: 2026-12-26
---

Added 2026-11-22 as PREREGISTRATION.md's fourth amendment, before any real run.

The rule-only record is still an accepted decision on the same files, so lint passes and the hook finds it; the record file in the cell is the same rule-only record, so opening it reveals no more than the hook delivered.

At 75 invented runs per arm per repository, only a large effect clears the Wilson interval; the amendment says NO DIFFERENCE DETECTED is the likely reading even if the reason helps.
