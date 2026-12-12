---
id: ASMP-0305
kind: assumption
title: the allocation lock excludes only within one worktree
disposition: accepted
reason: "flock on the repository root is an inode-scoped advisory lock: it serialises every reg process sharing that directory and nothing beyond it. A second clone, a `git worktree add`, and `reg bench` cells each have their own root, so they are unaffected by design."
reopen_when: A duplicate-id lands from two processes that shared one repository root, or reg gains a mode where several worktrees write to one record directory.
affects:
  - reglib/store.py
created: 2026-09-17
---

That cross-worktree shape is the CLONE problem, which ADR-0272 already answers with the three-stage gate and `reg renumber --collisions`. The two mechanisms are complementary and neither subsumes the other: this lock cannot reach a second root inode, and the gate cannot serialise two processes that share one.
