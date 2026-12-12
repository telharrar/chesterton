---
id: ADR-0542
kind: decision
title: A bench cell's lint excuses a dangling glob the repository still matches; the strip removed it, not the injection
disposition: accepted
reason: The strip deletes .claude/rules/reg/, so a record governing the rendered rules (ADR-0508 here) dangles in every stripped cell, and the 2026-11-23 agy smoke refused all eight as apply-errors. A path the repository holds can only have left the cell by the runner's hand. Any other error, a glob dangling in both included, still refuses the cell.
reopen_when: The strip removes anything besides .claude/rules/reg/ that records could govern, or an injected record's glob is found matching a path in the repository.
affects:
  - reglib/bench.py
symbols:
  - reglib/bench.py::cell_lint_errors
created: 2026-11-23
updated: 2026-12-02
---

- **Alternatives:**
  1. Refuse any lint error. The 2026-11-23 agy smoke did this, and refused all eight cells, because the strip had left ADR-0508's glob dangling.
  2. Ignore `dangling-glob` in cells. A broken injection, such as a mistyped `affects`, would then run as if it were sound.
  3. Do not strip the rendered rules. Claude loads those files by path, so `bare` would no longer be a control (ADR-0278).
  4. Excuse a dangling glob only when the repository itself still matches it (chosen).
- **Why this one:** a path the repository holds but the cell lacks can only have been removed by the runner, so excusing it hides nothing the injection did. Every other error still refuses the cell.
- **What it costs:**
  - Each dangling glob is matched once more, against the repository.
  - An injected record whose glob matches only a stripped path would be excused. Nothing the runner injects names the rendered rules today, and the reopen condition watches for that.
