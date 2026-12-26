---
id: ADR-0590
kind: decision
title: Identical verification commands share a measurement only by explicit request within one run
disposition: accepted
reason: Several records run the same expensive suite. Identical command strings alone cannot establish that the result is stable. With --reuse-identical the caller confirms that one observation suffices. Each record still gets its own outcome and history.
reopen_when: A default run skips an execution, a shared result survives into another invocation, or reuse changes the reported record order or history.
affects:
  - reglib/verify.py
  - reg.py
  - tests/test_reg_verify.sh
symbols:
  - reg.py::cmd_verify
  - reglib/verify.py::run
created: 2026-12-26
---

Group exact commands before scheduling workers. Never reuse an earlier run from the history file. Commands with different evidence requirements are separate checks even if they invoke the same suite.
