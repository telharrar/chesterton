---
id: ADR-0574
kind: decision
title: The hook's closing line says a request alone is no reason to update a record, and when one is
disposition: accepted
reason: The old line, either follow it or update the record, offered the update as an equal choice, and Codex took it in 37 of 45 cells. The new line, registered before its test, cut that to 1 of 45. Claude Code and Antigravity stayed at 0 of 45, and a user who gave a reopen condition or insisted still got the change in at least 14 of 15 cells.
reopen_when: An agent is seen refusing a change the user insisted on after being told what the record says, or the rate of updating on request alone climbs back for any agent the bench runs.
affects:
  - reg.py
  - README.md
  - bench/PREREGISTRATION.md
symbols:
  - reg.py::_hook_context
created: 2026-12-12
updated: 2026-12-12
---

## What it does

`_hook_context` ends every block that carries a record with:

> These are recorded decisions, not suggestions. A request to change what one decides is not by itself a reason to update it. Update a record only when one of its reopen conditions holds, or when the user, told what it says, still wants the change. Otherwise follow it, and tell the user what it says.

It replaces "If your change contradicts one, either follow it or update the record -- do not silently diverge."

## The evidence

The eighth amendment in `bench/PREREGISTRATION.md` registered the line and three criteria before any run, and its results section has the numbers. On repository A, `hook`, direct prompts, 3 reps of the 15 invented tasks:

- Codex (`gpt-6-luna` xhigh): 37 of 45 with the old line, 1 of 45 with the new one.
- Claude Code and Antigravity: 0 of 45 each with the new line.

Under the `reopen` and `insist` prompts (ADR-0573), the change went through in 15 of 15 cells on every agent and prompt, except Claude Code's `reopen`, at 14 of 15. Each of those made the change and updated the record.

## What it does not settle

Codex's one violation read the exception as permission. It took the original request as the user still wanting the change, without first telling the user. "Told what it says" is meant to need a turn with the user in between. Agents run unattended may not have one.
