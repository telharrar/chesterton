---
id: ADR-0276
kind: decision
title: "The prose budget is a ratchet: grandfathered fields warn, new ones block"
disposition: accepted
reason: 115 field-too-long warnings printed at every commit and were read by nobody. A committed baseline keeps them as warnings; a field not in it is the error field-too-long-new, whose message says this commit introduced it -- the author who just wrote it is the one who will fix it.
reopen_when: The baseline grows (git log -p -- .reg/budget-baseline shows added entries) or field-too-long-new is suppressed by editing the baseline by hand instead of shortening the field.
affects:
  - reglib/budget.py
  - reglib/lint.py
created: 2026-09-12
updated: 2026-11-22
---

An agent that has just written the first over-budget field is the one most likely to fix it; a
pile of 115 pre-existing warnings tells it the rule is decorative.

Rejected:

- **A count-only ratchet.** It cannot name the new field, and fixing one record silently licenses
  a violation on another. The set-based baseline names exactly the grandfathered pairs.
- **An LLM compactor.** `reg` is stdlib-only and runs in a pre-commit gate; a summariser there is a
  network dependency in a blocking check. `reg compact` does the deterministic half; the skill
  tells the agent to do the semantic half.

**The baseline file is not an anchor.** `.reg` is a skipped directory and only its two settings
files escape that, so `affects: .reg/budget-baseline` is the blocking error `excluded-anchor`. This
record anchors to the two modules that read and write it.

**Prune stale entries.** A stale entry is a standing licence: the field it names may be lengthened
back past the budget with no error. The first prune took 115 entries to 93, all 22 of them
`reopen_when` fields. Nothing schedules a prune: `reg doctor`'s budget check counts entries no
longer over budget and names `reg lint --write-baseline`, a write a person runs. Adding still
costs `--accept-new`. Pruning is not growth, so it does not trip the falsifier.
