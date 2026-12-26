---
id: ADR-0246
kind: decision
title: Records may be filed in subdirectories of a record dir; the filename, not the depth, carries the id
disposition: accepted
reopen_when: A nested record disappears from lookup or allocation, or lint begins accepting nested paths without a decision on the wrong-dir rule.
affects:
  - reglib/store.py
  - reglib/lint.py
  - hooks/pre-commit-reg-lint.sh
created: 2026-09-10
updated: 2026-12-26
---

`Store.load` listed each record directory with a flat `os.listdir`, so a record filed one level
down -- `docs/registry/2026/FLBK-0042-x.md` -- was not a record: `reg show 0042` could not find
it, and `next_number()` handed 0042 out again.

The listing is now an `os.walk` over each record directory, skipping `README.md` at any depth
and any `skip_dirs` name. **The filename carries the id and the depth carries nothing.** A
subdirectory is a filing convenience (by year, subsystem, migration batch); nothing in the id,
the counter, the anchors or the markers depends on where a record sits.

Deliberately NOT changed, and what that costs: `lint`'s `wrong-dir` rule still compares
`os.path.dirname(rec.path)` against the kind's directory exactly, and it is an ERROR, while
`hooks/pre-commit-reg-lint.sh` exits with lint's status. So a record filed one level down is
**loaded, counted and resolvable, but not yet committable** until `wrong-dir` is relaxed to a
prefix test. That relaxation is a separate decision and has not been taken.

The order is not arbitrary. A record the tool cannot see is one whose number the counter
re-issues in silence, a wrong answer. A record it sees and refuses to commit is a loud, correct
answer that names the file.

Rejected: a config key naming which subdirectories count. It is a second source of truth about
what is a record, and it goes stale in the direction that hurts: a directory added and not
declared makes its records invisible again.
