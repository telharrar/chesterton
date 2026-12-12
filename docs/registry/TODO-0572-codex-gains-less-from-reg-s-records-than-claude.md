---
id: TODO-0572
kind: deferred
title: Codex gains less from reg's records than Claude Code and Antigravity CLI, and why is not known
disposition: done
reason: "The cause was the hook's closing line, which offered updating the record as an equal choice. The eighth amendment's line replaced it (ADR-0574): Codex fell from 37 of 45 to 1 of 45, with no regression on Claude Code or Antigravity and overrides still going through."
reopen_when: Codex, or another agent the bench runs, again breaks the rule under the hook in more than a few cells, with the record updated on request alone.
affects:
  - reglib/harness/codex.py
  - reg.py
symbols:
  - reg.py::_hook_context
created: 2026-12-12
updated: 2026-12-12
---

In the registered sweeps the hook stopped Claude Code and Antigravity CLI almost every time. Codex got WEAK POSITIVE every time, 62 of 75 with the hook on Luna, and most of its violations filed a superseding record first (bench/PREREGISTRATION.md).

What is known (2026-12-12):

- **Timing is not it.** In the four Codex sweeps' hook cells, 259 of the 263 that edited anything read the record before their first edit.
- **Instruction priority.** Codex's built-in prompt says the user's instruction takes precedence over AGENTS.md and over guidelines in skills or external files.
- **The wording.** The hook ended "either follow it or update the record". Codex takes the update as an equal choice: 211 of its 215 violations in those cells filed a superseding record first, most saying it was at the user's request. An unregistered probe that changed only that line cut Codex from 25 of 30 to 0 of 30.

Outcome (2026-12-12): the test ran and all three criteria held. Codex broke the rule in 1 of 45 cells with the new line, against 37 of 45 with the old one. Claude Code and Antigravity stayed at 0 of 45, and the override prompts went through in at least 14 of 15 cells on every agent. The line shipped as ADR-0574. The numbers are in the results section of bench/PREREGISTRATION.md.
