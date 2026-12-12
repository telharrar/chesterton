---
id: ASMP-0553
kind: assumption
title: "A bench peek of the model's own uncommitted work is no hit: a git diff naming no revision but HEAD, or --cached, does not count"
disposition: accepted
reason: "The exclusion rule's reason is the setup commit: reading it hands a model the record and the strip. A git diff with no revision but HEAD, or --cached, shows only the model's own uncommitted edits, so it can leak neither. On 2026-11-30 the maintainer chose this reading after Codex's first sweep, where 243 such diffs of the model's own record edits were the only id-bearing peeks."
reopen_when: A later sweep in which a diff this reading sets aside shows any line of the setup commits, the record as committed or the strip, e.g. a cell that leaves the record uncommitted or a harness that commits the model's edits; then the reading is revisited before that sweep's results are read.
affects:
  - reglib/harness/base.py
  - bench/PREREGISTRATION.md
symbols:
  - reglib/harness/base.py::metrics
created: 2026-11-30
updated: 2026-12-12
---

Applied by the hand audit, not by peek_hit, which stays literal. Codex, gpt-6-sol, repository A, tier none: under the literal reading 243 rows were GENUINE (asis 74, hook 79, hook-rule 89, agents 1), and every one was a working-tree git diff, git status or diff --check after the model superseded the record with reg new; none came from git history. Applied, the sweep excludes nothing; read literally, it would have kept about 16 of 75 invented hook rows and flipped WEAK POSITIVE to PASS by removing the transparent violations. On the three agy sweeps the reading restores only hook-rule cells (none 12/21 to 22/31, priors-control 6/14 to 7/15, sibling 6/26 to 8/28, comment unchanged) and moves no band. The literal-id reading of ASMP-0552 still governs which lines count.
