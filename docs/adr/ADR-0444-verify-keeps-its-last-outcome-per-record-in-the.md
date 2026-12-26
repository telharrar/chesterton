---
id: ADR-0444
kind: decision
title: verify keeps its last outcome per record in the clone's git dir, never in the tree
disposition: accepted
reason: "History is per-clone state: which checks reopened in this clone, when. In the tree it would need a gitignore every adopter must add, or it gets committed and every weekly run is a diff. The git common dir is per clone, shared by worktrees, and outside every commit. Outside git no history is kept, and the run says so."
reopen_when: A consumer needs verify history shared across clones or machines -- a CI job comparing with the previous CI run -- which a per-clone file cannot give.
check: bash tests/check-suite.sh tests/test_reg_verify.sh
affects:
  - reglib/verify.py
created: 2026-09-24
updated: 2026-12-26
---

TODO-0437 left the location open, and said that whether the history is
git-ignored is itself a decision.

**What is kept.** One JSON object mapping each record id to its last outcome,
when it was measured, and a short hash of the check command. It holds only the
last outcome, not a log, which is all "newly reopened" needs. A run merges into
it, so `--changed` updates only the records it ran. A record whose check has
been rewritten is not compared: the new command is a new measurement, not a
change of state.

**Where.** `git rev-parse --git-common-dir`, then `reg/verify-last.json`.
Three alternatives were rejected:

- `.reg/verify-last.json` in the tree. Every adopting repository would have to
  ignore it, and the ones that forgot would commit a changing file on every
  run.
- A home-directory state file keyed by repository path. Two clones of one
  repository are different machines' worth of state, and a path key breaks
  when the clone moves.
- Nothing at all. That is the status quo the TODO was filed against.

The common dir is shared by worktrees, so one clone has one history. Outside a
git repository no history is kept: the run says so on stderr and otherwise
behaves as before.

**What it costs.** CI gets nothing from this, since a fresh checkout has an
empty git dir. A CI job that wants "newly reopened" has to cache the file, or
this record reopens.
