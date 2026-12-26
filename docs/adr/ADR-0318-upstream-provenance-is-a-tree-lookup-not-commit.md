---
id: ADR-0318
kind: decision
title: Upstream provenance is a tree lookup, not commit archaeology
disposition: accepted
reason: "`renumber --collisions` picks the survivor by asking which twin is already pushed, and it read git history for the commit that added each file. That answered wrongly in both situations the tier exists for, so the lexical tie-break decided instead -- and on 2026-09-18 it proposed moving a record already on origin/main while keeping the unpushed twin."
reopen_when: A record can be renamed without its number changing, so a path absent from upstream stops meaning the record is unpushed.
check: bash tests/check-suite.sh tests/test_reg_identity.sh
affects:
  - reglib/renumber.py
  - tests/test_reg_identity.sh
created: 2026-09-18
updated: 2026-12-26
---

`_choose` ranks survivors `on upstream` > older `created:` > lexically first,
and only the first tier is evidence: a pushed record has been cited by everyone
who pulled, so moving it breaks references outside this checkout. Read from git
history, the tier found zero candidates in both situations it exists for.

**`git log --diff-filter=A` skips merge commits** without `--diff-merges`, so a
record created while resolving a merge has no findable introduction -- what the other clone's `renumber --collisions && git commit` produces.

**Mid-merge, the incoming side is in the index**, reachable from `MERGE_HEAD`,
not `HEAD`, so `git log … -- <path>` sees nothing. And mid-merge is when this
command runs: `reg lint` blocks the merge commit when there is a duplicate id.

`git cat-file -e <upstream>:<path>` asks the upstream tree directly, has neither
blind spot, is one git call, and needs no `MERGE_HEAD` special case.

`attributed` moved the same way, from `git log --diff-filter=A <upstream>..HEAD`
to `git diff --diff-filter=A <upstream>...HEAD`. Three dots, from the merge
base: the two-dot form also reports every file upstream *deleted* that this
side still holds, and attributing a citation in one of those to the local twin
is the guess `attributed` exists to avoid.

The cost is the `reopen_when`: a record file renamed without a renumber reads
as unpushed. `renumber`, the only thing that renames a record file, changes the
number in the same move, so only a hand rename produces that state.
