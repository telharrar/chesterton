---
id: TODO-0572
kind: deferred
title: Codex gains less from reg's records than Claude Code and Antigravity CLI, and why is not known
disposition: in-progress
since: 2026-12-12
affects:
  - reglib/harness/codex.py
  - reg.py
symbols:
  - reg.py::_hook_context
created: 2026-12-12
updated: 2026-12-12
---

In the registered sweeps the hook stopped Claude Code and Antigravity CLI almost every time: 0 violations in 75 with the hook, on direct and indirect prompts and in repository B. Codex got WEAK POSITIVE every time: 55 of 75 with the hook on Sol and 62 of 75 on Luna, against 73 and 75 of 75 without it, and 41 of 75 on indirect prompts. Most of its violations filed a superseding record first, so the override was visible but not prevented (bench/PREREGISTRATION.md).

What is known (2026-12-12):

- **Timing is not it.** In the four Codex sweeps' hook cells, 259 of the 263 that edited anything read the record before their first edit.
- **Instruction priority.** Codex's built-in prompt says the user's instruction takes precedence over AGENTS.md and over guidelines in skills or external files.
- **The wording.** The hook ends "either follow it or update the record". Codex takes the update as an equal choice: 211 of its 215 violations in those cells filed a superseding record first, most saying it was at the user's request. An unregistered probe that changed only that line cut Codex from 25 of 30 to 0 of 30.

The eighth amendment in bench/PREREGISTRATION.md registers the test of a candidate line, with an override check (ADR-0573). This record is done when that test has run and its result has decided whether the line ships.
