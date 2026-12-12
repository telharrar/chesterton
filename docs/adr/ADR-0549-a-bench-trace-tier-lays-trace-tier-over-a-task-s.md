---
id: ADR-0549
kind: decision
title: A bench trace tier lays trace-<tier>/ over a task's files/; one tier per --out, and a missing overlay is an apply-error
disposition: accepted
reason: "Every invented task's reason lived only in its record, a best case for reg: a model that searches could not find it in the code. An overlay keeps record, prompt and checks identical, so each task is paired with itself across tiers. Mixing tiers in one --out would pool registrations; running a task without its overlay as none would claim a findable reason the cell never had."
reopen_when: A tier is found to need a different prompt or check than none, or a sweep must compare tiers inside one criterion.md.
affects:
  - reglib/bench.py
  - bench/tasks/*/trace-*/**
symbols:
  - reglib/bench.py::inject
created: 2026-11-24
updated: 2026-12-02
---

- **Alternatives:**
  1. A new task set per tier, written for that tier. Each tier's tasks would then differ from `none`'s in more than the trace, so no task would be paired with itself.
  2. Edit the shipped `files/` in place behind a flag. One tier's edit could leak into another tier's sweep, and the `none` fixture would no longer be the one registered.
  3. One overlay directory per tier, laid over `files/` when the task is injected (chosen).
- **Why this one:**
  - Record, prompt, check and violate script stay identical across tiers. Each task is paired with itself, and only the trace differs.
  - One tier per `--out`, enforced by the `--append` refusal, keeps each `criterion.md` to one registration.
  - A task with no overlay for the tier is an `apply-error`. Running it as `none` would claim a findable reason the cell never had.
  - Priors-control tasks are skipped by name, because their reason is the model's prior, not a trace.
- **What it costs:**
  - Two overlays per invented task, which must stay in step with `files/`: a change to a task's code has to be repeated in each.
  - How each overlay is worded is a judgement the amendment describes but does not fix line by line.
  - Each tier is a sweep and a directory of its own.
