---
id: ADR-0477
kind: decision
title: The Apache-2.0 licence covers the whole chesterton repository
disposition: accepted
reason: LICENSE sits at the repository root and names no path, which by convention licenses the whole tree; every file here -- code, tests, skills, docs and the invented benchmark fixtures -- is the named copyright holder's own work, so no part needs a different licence. The choice of Apache-2.0 itself stands as ADR-0312 argued it.
reopen_when: A commit by an author other than the named copyright holder lands, material under a different licence or third-party copyright enters the repository, or the verbatim LICENSE text is edited.
check: "test \"$(sha256sum LICENSE | cut -d\" \" -f1)\" != cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30 || test -n \"$(git log --format=%an | sort -u | grep -vxF \"Till El Harrar\")\""
supersedes:
  - ADR-0312
affects:
  - LICENSE
  - NOTICE
  - README.md
created: 2026-09-27
updated: 2026-12-12
---

Replaces ADR-0312, which chose the licence but left its scope beyond the code unstated until the tool was published (TODO-0455).

Checked 2026-09-27 before deciding: all commits have one git author; `git grep` finds no copyright, SPDX or licence notice outside LICENSE, NOTICE and two test fixtures that print an invented `Copyright \xa9 2020` banner; the benchmark tasks are invented for this repository (ADR-0271). So the root licence already covered everything in practice, and this record states it.

The check fires if LICENSE stops being the verbatim upstream text (the hash ADR-0312 pinned) or if `git log` shows a second author. A third-party file arriving under its own licence cannot be detected mechanically and stays prose in `reopen_when`.
