---
id: ADR-0592
kind: decision
title: Verification timeouts stop the check process group before reaping its leader
disposition: accepted
reason: Killing only the shell let a child finish after a timeout. A new POSIX session isolates each check from the caller and parallel workers. Keeping the leader unreaped while draining the pipe prevents its group ID from being recycled before cleanup.
reopen_when: A child in the same process group survives cancellation, a supported platform lacks process groups, or a check must contain descendants that deliberately detach.
affects:
  - reglib/verify.py
  - tests/test_reg_verify.sh
symbols:
  - reglib/verify.py::_run_check
created: 2026-12-26
---

A child can inherit the output pipe after the leader exits. The deadline covers both reading and waiting. A missing group during cleanup means the exit raced the signal. Preserve the timeout outcome in that case. Propagate other signaling errors. Without POSIX groups verification reports UNEVALUABLE.
