---
id: FLBK-0551
kind: fallback
title: record_changed reports unknown when the cell can no longer say, and skips a record-named path it cannot read
disposition: accepted
reason: It runs after the paid agent run and outside run_cell's error handling, so a raise would end the whole sweep. A directory named like a record, a dangling link, a removed .git or a broken .reg/config could each raise. A cell that cannot be diffed or listed is None, counted as unknown and never as silent; an unreadable path is skipped, as it can name no record.
reopen_when: Unknown rows are a visible share of a sweep's violations, so the split is read off too few rows; or record_changed moves inside run_cell's try.
affects:
  - reglib/bench.py
symbols:
  - reglib/bench.py::record_changed
created: 2026-11-24
updated: 2026-12-12
---

**Unknown becomes:** record_changed set to None, counted as unknown and never as silent.

**Blast radius:** the cell keeps its row without the record_changed signal, and the sweep goes on.
