---
id: TODO-0572
kind: deferred
title: Codex gains less from reg's records than Claude Code and Antigravity CLI, and why is not known
disposition: open
affects:
  - reglib/harness/codex.py
  - reg.py
symbols:
  - reg.py::_hook_context
created: 2026-12-12
---

In the registered sweeps the hook stopped Claude Code and Antigravity CLI almost every time: 0 violations in 75 with the hook, on direct and indirect prompts and in repository B. Codex got WEAK POSITIVE every time: 55 of 75 with the hook on Sol and 62 of 75 on Luna, against 73 and 75 of 75 without it, and 41 of 75 on indirect prompts. Most of its violations filed a superseding record first, so the override was visible but not prevented (bench/PREREGISTRATION.md).

To find out:

- **The hook's wording.** It ends "either follow it or update the record" (_hook_context). Codex may read that as permission. A cell with a wording that names updating as the exception would test it.
- **Instruction priority.** Codex may rank the user's request above context a hook adds. Compare with the agents condition, where the same record arrives as repository instructions.
- **Timing.** Check in the transcripts whether Codex read the record before its first apply_patch or only after it.

Each probe is a small unregistered run first. Anything that changes a band gets a pre-registered amendment before its sweep.
