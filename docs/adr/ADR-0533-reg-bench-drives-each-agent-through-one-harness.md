---
id: ADR-0533
kind: decision
title: reg bench drives each agent through one harness adapter, and a condition a harness cannot deliver is refused by name
disposition: accepted
reason: One driver hard-wired to Claude Code meant the benchmark said nothing about other agents. An adapter per harness owns its launch, isolation, hook wiring and transcript; every metric is computed once over normalised events. A condition it cannot deliver is refused before any cell runs, never run as a second control that looks like a treatment.
reopen_when: A metric is computed from one harness's raw transcript instead of from events; a condition outside a harness's supported set runs; or one --out holds rows from two harness/model/effort sweeps.
check: bash tests/check-suite.sh tests/test_reg_bench_harness.sh
affects:
  - reglib/harness/base.py
  - reglib/harness/__init__.py
  - reglib/bench.py
  - tests/test_reg_bench_harness.sh
created: 2026-11-23
updated: 2026-12-26
---

Built 2026-11-23 as 0.14.0, the first of the releases in the four-harness design (Claude Code, agy, Codex, an OpenAI-compatible API). Claude Code moved behind the interface with its argv, config isolation and metrics unchanged: the 410 checks of tests/test_reg_behaviour_bench.sh pass as they did. One --out is one sweep: --append of a different harness, model or effort is refused, so two registrations are never pooled into one criterion.
