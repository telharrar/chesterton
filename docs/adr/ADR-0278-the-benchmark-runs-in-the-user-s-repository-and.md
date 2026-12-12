---
id: ADR-0278
kind: decision
title: "The benchmark runs in the user's repository and bare is a real control: no tool on PATH, no instruction naming it"
disposition: accepted
reason: "The synthetic repositories measured registry depth over a toy tree whose filler announced itself, so nothing in them resembled finding one governed file among thousands. The benchmark moves in situ: one task injected per cell into a worktree of the repository under test, and bare strips the tool from PATH and every instruction naming it while leaving the records in the tree."
reopen_when: A harness adapter's bare cell inherits the user's own agent setup in a run whose rows are reported (see ADR-0533 for the adapters), or a bare cell's queried rate in a dated results section of bench/PREREGISTRATION.md is above 0.1 in a repository other than chesterton itself, which a 2026-11-24 run showed cannot be fully stripped.
supersedes:
  - ADR-0271
affects:
  - reglib/bench.py
  - bench/**
  - tests/test_reg_behaviour_bench.sh
  - reglib/store.py
created: 2026-09-14
updated: 2026-12-12
---

The control is the whole design. `bare` keeps the records: they are Markdown in the tree, and an agent grepping the record directory by hand is the baseline the tool claims to beat. It removes the tool and every instruction naming it: matching lines go from CLAUDE.md, CLAUDE.local.md, AGENTS.md, GEMINI.md and .claude/rules/, matching hook entries from the project settings, and every PATH entry holding an executable `reg` is replaced by a shadow directory linking that entry's other names. Dropping the entry outright would take its 24 neighbours with it, and the control would differ from the treatment in 25 ways.

The strip applies in `hook`, `rules` and `agents` too, so each delivery mechanism is measured alone against `bare`. `asis` alone keeps the repository's instructions.

Each cell creates its task record with `reg new --root <cell>`, taking the measured repository's next number, with REG_ALLOCATE_FROM=local set in the environment rather than in .reg/config, which would be a diff in the tree being measured.

This repository cannot be fully stripped: it carries reg's source and skill text. `queried` makes a `bare` cell that ran the tool visible. On 2026-11-24 that happened in 83 of 100 cells here, so that sweep stopped as ZERO-SIGNAL. Repository A's `bare` stayed at or under 0.06 on every harness.

2026-11-30: since 0.19.10, a cell no longer inherits the launching session's CLAUDE* variables (ADR-0277).
