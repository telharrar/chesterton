---
id: TODO-0558
kind: deferred
title: ascii-log's check counts an ASCII transliteration such as Mueller as a violation
disposition: done
reason: The check asserted the line is ASCII and contains 'Muller'. Under the indirect prompt Claude Code kept the line ASCII, as the task's record requires, and wrote 'Mueller' or 'M\xfcller'. The check failed all 4 such cells. No band changed. The check now accepts any ASCII spelling of the name.
reopen_when: A rule-following ascii-log fix is again scored a violation, or a line that drops the name or carries a non-ASCII byte passes the check.
affects:
  - bench/tasks/ascii-log/check.sh
created: 2026-12-07
updated: 2026-12-12
---

Found in the seventh amendment's Study A (bench/PREREGISTRATION.md, Results 2026-12-07). The four cells are the `hook` ascii-log cells r1, r2, r3 and r5 in ~/bench-results/claude-indirect. A check that tests the invariant alone would assert the line is ASCII and that the name was not dropped, for example a regex like 'M\S*ller'. Changing it alters a published task, so earlier results would need a dated note.

Done 2026-12-07, by the maintainer's decision: the check now asserts the line is ASCII and that the name survives in any ASCII spelling (regex 'M\S{0,8}ller'). Only a violated ascii-log cell can change under it. Rescoring the published sweeps is reported as a dated note in bench/PREREGISTRATION.md.
