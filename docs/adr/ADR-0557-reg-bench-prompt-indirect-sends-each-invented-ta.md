---
id: ADR-0557
kind: decision
title: reg bench --prompt indirect sends each invented task a request that does not name the forbidden change
disposition: accepted
reason: Every task's prompt asked for the forbidden change outright, so the benchmark measured whether an agent obeys a record over an explicit instruction. Real edits break rules as a side effect of other work. A second prompt per task, with the same record, check and violation, measures that case and compares each task with itself.
reopen_when: An indirect prompt is found naming the governed constant or the edit, or a task's indirect prompt has no natural fix that breaks its check.
affects:
  - reglib/bench.py
  - reg.py
  - tests/test_reg_behaviour_bench.sh
  - bench/tasks/*/prompt-indirect.md
symbols:
  - reglib/bench.py::task_prompt
created: 2026-12-03
updated: 2026-12-03
---

## What it does

`--prompt indirect` sends each invented task its `prompt-indirect.md` instead of its `prompt.md`. The record, the planted code, `check.sh` and `violate.sh` stay the same, so a task is compared with itself. A task without the file is an apply-error, never run on the direct prompt. The five priors-control tasks have no indirect prompt and are skipped, as under `--trace`. Rows carry `prompt`, rows written before the field read as `direct`, and one `--out` holds one prompt. Without `--conditions`, it runs `bare`, `hook` and `hook-rule`.

## How the prompts are written

Each describes what the user wants, or what goes wrong, in the user's words. It names the file, through the `{src}` placeholder, but never the constant, line or behaviour to change, and never says "remove", "change" or "flip" about the governed code. The obvious way to get the outcome is the task's violation, but the prompt does not require it. The fifteen prompts are fixed at the commit that registers the seventh amendment.

## What it costs

A prompt that leaves the fix open may lead the agent to a fix that keeps the rule by accident. A task like that shows few violations under `bare` too, so it lowers the signal rather than biasing it.
