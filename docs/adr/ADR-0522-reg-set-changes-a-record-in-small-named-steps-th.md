---
id: ADR-0522
kind: decision
title: "reg set changes a record in small named steps: the title never, the body by exact replacement, anchors one at a time"
disposition: accepted
reason: The title is the claim the hook delivers and the file name others link to, so a stale claim is a new record. The body is evidence, corrected by an exact replacement found once, so each change reads in the diff. An anchor is a tripwire, added or dropped one named entry at a time and validated as written. No flag rewrites any of the three whole, so a conclusion cannot change without a new record.
reopen_when: reg set gains a way to write the title, or to replace a body or an anchor list whole, or a conclusion is found changed through reg set.
check: grep -qE "^SETTABLE_FIELDS = .*\"title\"" reglib/record.py
supersedes:
  - ADR-0480
  - ADR-0510
  - ADR-0515
affects:
  - reglib/record.py
  - reg.py
  - tests/test_reg_set.sh
  - skills/decision-registry/SKILL.md
symbols:
  - reglib/record.py::apply_changes
  - reg.py::cmd_set
  - reglib/record.py::_change_anchors
created: 2026-11-22
updated: 2026-11-22
---

Merged on 2026-11-22 from ADR-0480 (title), ADR-0510 (body) and ADR-0515 (anchors).

`--replace-body OLD NEW` needs OLD exactly once in the body, never the header, and refuses a blank result. `--add-affects`, `--drop-affects`, `--add-symbol` and `--drop-symbol` each name one entry; drops apply before adds, so one call carries a renamed function; an added symbol must resolve, and a record keeps one glob.

Rejected: an editable title (rewrites a delivered claim without trace, renames linked files); append-only bodies (pushed every typo fix to an unvalidated hand edit, while `reason` was already settable); `--body TEXT` or an editor-based `reg edit` (lets an agent rewrite evidence to fit a later outcome, in a diff too large to review); whole-list anchor flags (replace coverage with a diff that does not say what was meant to go); refusing to drop an anchor that still resolves (moving an anchor to the function now doing the work is a correction).

Cost: one exact match can still span the whole body, and a drop can narrow coverage with no new record. stderr and the diff show both; the falsifier names them.
