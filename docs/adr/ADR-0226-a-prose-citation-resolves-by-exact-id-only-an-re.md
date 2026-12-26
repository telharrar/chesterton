---
id: ADR-0226
kind: decision
title: A prose citation resolves by exact id; only an @reg marker resolves by number
disposition: accepted
reason: A marker is followed by the tool, so the number is the identity and a re-kind must not break it. A citation is followed by a person, who reads `ADR-0176` and looks for an ADR. Resolving that by number lands them on an unrelated `ASMP-0176` and reports a prefix warning instead of the fact that the target does not exist. A citation also has the minted shape; `ADR-00` is a specimen, not a pointer.
reopen_when: A record changes prefix while keeping its number, or format_id stops padding numbers to at least four digits.
check: git log --diff-filter=R --name-status --format= -- docs/adr docs/registry | awk 'NF==3{split($2,a,/-/);split($3,b,/-/);if(a[2]==b[2]&&a[1]!=b[1]){print;f=1}}END{exit !f}' || ! grep -q ':04d' reglib/record.py
affects:
  - reglib/lint.py
  - reglib/record.py
symbols:
  - reglib/lint.py::_prose_refs
  - reglib/record.py::format_id
created: 2026-09-08
updated: 2026-12-26
---

`dangling-marker` read only `@reg` markers, so a renumber that left a record's prose behind was
silent. It happened: `ADR-0196` and `FLBK-0197` were renumbered from 0176/0177, five citations
were left behind, and `reg lint` stayed green.

**Rejected: resolving by number, as markers do.** The first implementation did: an unrelated `ASMP-0176` existed, so the finding was a prefix warning about the wrong record.
The error names what the number *does* resolve to, because a re-kind and a wrong number need
opposite fixes and only the author can tell which.

**A citation has the minted shape.** `format_id` mints with `:04d`, so the citation pattern is a
constant separate from `ID_NUMBER` (`\d{1,6}`, right for what a human types, `reg show 12`);
narrowing `ID_NUMBER` would break bare-number lookup. The wide pattern once raised an ERROR on
`ADR-00` matched out of a regex in a header. Both boundaries are `[A-Za-z0-9_]`; a trailing `-`
(the filename form `ADR-0012-slug`), `'`, `.`, `,` and `)` are allowed.

**Code-formatted ids are skipped**, which lets the rule be an error: backticks mark a specimen,
not a pointer. Measured when written: 38 of 38 bare references resolved; the one unresolvable id
was code-formatted. `_body_paths` reads backticks the opposite way, deliberately.

**Cost.** A re-kind turns every prose citation of the old prefix red at once; the fix is a
mechanical sweep. Scope is records only: other prose would fire on 26 legitimate non-ids here.
