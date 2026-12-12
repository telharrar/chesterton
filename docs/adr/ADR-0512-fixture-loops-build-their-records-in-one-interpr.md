---
id: ADR-0512
kind: decision
title: Fixture loops build their records in one interpreter through reg_batch
disposition: accepted
reason: "Forty reg new calls were forty interpreters. reg_batch runs one reg command per stdin line through reg.main() in a single process, and the files are byte-identical (diffed over the pipe suite's 96 records). Only fixtures are batched: every command a suite asserts on still runs as its own process."
reopen_when: A batched fixture differs from the same commands run one process each; a batch spans roots or langset keys, while each Config extends reglib/langset.py's tables and never unregisters (ADR-0275); or reg new starts keeping state per process.
affects:
  - tests/_reg_cli.py
  - tests/_test_lib.sh
  - tests/test_reg_pipe.sh
  - tests/test_reg_hook_budget.sh
  - tests/test_reg_records_gate.sh
created: 2026-10-05
---

Batched: the pipe suite's 2 x 48 records, hook_budget's four fixture loops (72 records) and the
40 records of "lint stays linear". At load ~10 the pipe suite went 20.5s -> 8.1s and
hook_budget 22.0s -> 10.4s, the launcher's share included.

A batch stops at the first command that fails and exits with its status. A loop piped into it
runs in a subshell, so a file or variable the loop makes is made in a loop of its own first,
and the caller's `|| exit 1` sits in the main shell where it can end the suite.

Not batched: `reg tool` commands, since reglib/tools.py caches `.reg/tools.local` per root
and process, and the concurrency suite, whose subject is separate processes.
