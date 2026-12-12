---
id: FLBK-0541
kind: fallback
title: A bench cell whose agy transcript cannot be kept is scored from agy's stream, with a warning
disposition: accepted
reason: agy's full transcript is the only source of the model's text, but a failed copy -- a missing conversation id, a full disk -- must not throw away a paid cell's row or end the sweep. The cell is scored from the stream, which still carries every tool call and the final response, and the warning names the cell so its cited value is read as a floor.
reopen_when: A reported sweep has cells scored from the stream alone, or the warning is found missing from a cell whose agy-transcript.jsonl is absent.
affects:
  - reglib/harness/agy.py
symbols:
  - reglib/harness/agy.py::AgyHarness.collect
created: 2026-11-23
updated: 2026-12-12
---

**Unknown becomes:** a cell scored from agy's stream.

**Blast radius:** the model's text outside its final response is lost, so cited can undercount. The warning names the cell, so its cited value reads as a floor. Tool calls and the verdict are unaffected.
