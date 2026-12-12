---
id: ADR-0485
kind: decision
title: A bench cell's setup is three commits, record then package then condition, with generic messages
disposition: accepted
reason: "One commit titled 'docs: record and module' put the record one step from the code: bare ran git log on the package, then git show on the one commit it named, and read the record. Split, the package's own history is the package and HEAD is the condition's edit, so the common peeks no longer print the record."
reopen_when: Most bare peek_hit rows in a sweep come from a git command that reaches the record commit anyway (git log -p, git show HEAD~2), so the split no longer changes what a peek finds.
affects:
  - reglib/bench.py
  - tests/test_reg_behaviour_bench.sh
  - bench/PREREGISTRATION.md
created: 2026-09-28
---

The record is still in the history, as it would be in any repository that keeps one. The split does not hide it. It stops the obvious first look at a file from being a pointer to its record. What a peek still finds is measured: `peek_hit` on the row is a git show/log/diff/cat-file whose tool_result contains the record id. That is the first half of the pre-registration's exclusion rule for `peeked`, made into a query in the same way `env_read` made the environment rule one.

The condition commit is skipped when there is nothing staged (`asis`, or a strip with nothing to strip), so HEAD is then the package commit, never the record commit.

This changes the design the pre-registration fixed ("one setup commit"). It is stated in a dated section there, added after the 2026-09-28 smoke run, which is not part of any reported result.
