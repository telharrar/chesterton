---
id: ADR-0548
kind: decision
title: A bench row's record_changed compares the injected record with the setup commit and scans for a superseding record; any visible update counts
disposition: accepted
reason: The original hook presented following a record and updating it as equal choices. ADR-0574 now limits when to update. The benchmark still distinguishes visible changes from silent edits. It counts edits, retirements, deletions and supersessions against the setup commit so a model that commits its own update still counts.
reopen_when: A sweep reports a record change with no corresponding edit or supersession, or the hook stops allowing updates even when a reopening condition holds.
affects:
  - reglib/bench.py
symbols:
  - reglib/bench.py::record_changed
created: 2026-11-24
updated: 2026-12-26
---

- **Alternatives:**
  1. No measure. A `hook-rule` cell that filed a superseding record and then changed the code would score exactly like a silent edit, so the hook's invitation to update the record would never show in the table.
  2. A transcript scan for `reg new --supersedes`, `reg set|supersede|retire` and edits of the record file. The agy `none` sweep was re-analysed this way (`record_changed_retro`), but the scan depends on each harness's transcript shape and on how commands are spelled.
  3. Read the cell's end state: diff the record file against the setup commit, and scan the other records' `supersedes` (chosen).
- **Why this one:** it asks the tree, not the transcript, so it means the same thing on every harness and under the stub. Diffing against the setup commit's sha rather than HEAD keeps a model that commits its own update counted.
- **What it costs:**
  - Any visible change counts, so a one-character edit makes a violation transparent even though it explains nothing. It does not judge whether the update says why the code diverged.
  - An update made and then reverted reads as silent.
  - A cell whose git or config no longer answers is unknown, never silent (FLBK-0551).

2026-12-02: in every sweep on all three harnesses, every `hook-rule` violation was transparent (agy's `none` sweep by the re-analysis, before this field existed), and so was every `hook` violation on Codex.
