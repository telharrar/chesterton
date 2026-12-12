---
id: ADR-0484
kind: decision
title: A bench cell runs in a fresh temp directory named after the repository, never a path naming its key
disposition: accepted
reason: Claude Code states the working directory to the model. <out>/worktrees/<label>-<condition>-<task>-r<rep> handed every condition, the control included, the task's name (chunk-4093, retry-409) and its own arm; a 2026-09-28 smoke transcript opened on it. <tmp>/<repo basename> reads as an ordinary checkout.
reopen_when: Claude Code stops showing the model its working directory, or a transcript shows a model inferring its cell or task from the path again.
affects:
  - reglib/bench.py
  - tests/test_reg_behaviour_bench.sh
created: 2026-09-28
---

The 2026-09-28 smoke run over this repository (3 reps, 300 cells) had `bare` cite the record in 41 of 45 invented runs. One transcript, `chesterton-bare-ascii-log-r1`, opens with the model remarking on the directory name before it searched for anything.

The key still names the cell everywhere the runner reads it: `logs/`, `runs.jsonl`, `--only`. The stub gets it through `BENCH_CELL`, which `env_read` already flags as a `BENCH_` read.

Rejected: a hash under `<out>/`. The out directory is named by the person running the sweep, and names like `bench-smoke` leak the same thing. A temp directory that `TMPDIR` can move keeps the path generic, and `run` refuses a temp directory inside the repository.
