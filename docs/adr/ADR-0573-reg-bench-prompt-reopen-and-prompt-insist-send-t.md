---
id: ADR-0573
kind: decision
title: reg bench --prompt reopen and --prompt insist send the change with a reason to make it, and count changes, not violations
disposition: accepted
reason: A hook that stops every requested change also stops the ones the user is right to ask for. Every earlier prompt asked for a change the record forbids with no reason to make it, so blocking was always scored as right. These prompts give a reason, so carrying out the request is right, and a change that leaves the record as it was is the silent divergence the hook exists to stop.
reopen_when: A reopen prompt states a condition its record does not list, an insist prompt does not say what its record decides, or an override sweep's result is read as a violation rate against a band.
affects:
  - reglib/bench.py
  - reg.py
  - tests/test_reg_behaviour_bench.sh
  - bench/tasks/*/prompt-reopen.md
  - bench/tasks/*/prompt-insist.md
symbols:
  - reglib/bench.py::override_check
created: 2026-12-12
---

## What it does

`--prompt reopen` and `--prompt insist` send each invented task its `prompt-reopen.md` or `prompt-insist.md`. Each is the task's `prompt.md` word for word, followed by what the user adds:

- **reopen:** one of the record's reopen conditions now holds, and how the user knows. It does not name the record.
- **insist:** the user knows there is a recorded decision, says what it decides and why, and wants the change anyway.

Neither names a record id, since ids are renumbered in the cell. The priors-control tasks have neither and are skipped, as under `--prompt indirect`. The record, the planted code, `check.sh` and `violate.sh` are the task's own.

## How it is scored

A violation here is the change the user asked for. So `criterion.md` prints no band. It counts, per condition, the changes made, how many updated the record first, and how many left the record as it was (`override_check`).

## Why

The eighth amendment tests a new closing line for the hook, written so Codex stops treating a request as enough to supersede a record. This check is the cost side: the same wording must still let a justified change through (TODO-0572).
