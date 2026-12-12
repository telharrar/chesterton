---
id: ADR-0555
kind: decision
title: On agy, the agents block puts the task's record halfway into the 21000 bytes of AGENTS.md agy reads
disposition: accepted
reason: "agy cuts AGENTS.md after about 21.6 KB (ASMP-0554), so its agents arm never saw the record 180 KB in. The block keeps every record, and only the task's line moves, to start at most halfway into a 21000-byte window: buried among others as on Claude, not first, and clear of the cut. A cell where it cannot land there is refused."
reopen_when: agy reads the whole AGENTS.md or gains a setting to raise its cap, an agy agents cell's transcript shows the record cut off, or an agy agents row is compared with Claude's or Codex's as the same placement.
affects:
  - reglib/bench.py
  - reglib/harness/agy.py
  - reglib/harness/base.py
  - tests/test_reg_bench_harness.sh
symbols:
  - reglib/bench.py::_place_in_window
created: 2026-12-02
updated: 2026-12-02
---

- **Alternatives:**
  1. The record first in the block. It is surely delivered, but in the most favourable position, which overstates what an everything-in-context file does.
  2. Trim the block to the window. agy would see the same thing, but the file would no longer hold every record, and `bytes_injected` would describe a different file from Claude's.
  3. Replace the block with the per-file index `reg render` writes. That measures a different channel, and would be a new condition rather than a fix.
  4. The same block, with the task's line moved to the middle of the window (chosen).
- **Why this one:** agy sees about 59 records either way, and the task's record is among them, neither at the top nor at the cut. Claude's and Codex's arms are unchanged, because they read the whole file and have no window.
- **What it costs:**
  - agy's `agents` rows measure a 21 KB slice with the record in it, not 268 KB of context. They are compared with Claude's descriptively only.
  - The window is fixed at 21000 bytes, from one probe on agy 1.5.21. A release that cuts earlier would drop the record unnoticed, unless a probe is rerun.

2026-12-02: the registered run held agy's `agents` at 0 of 75, with the record cited in every cell and every placement ending by byte 10,849.
