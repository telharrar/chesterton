---
id: ASMP-0543
kind: assumption
title: agy loads a workspace AGENTS.md, and edits under --mode accept-edits though it reports request-review
disposition: accepted
reason: "Checked 2026-11-23, agy 1.5.15: a canary instruction in a scratch repo's AGENTS.md reached the reply without the model reading the file, and a one-line edit landed. Neither is in agy's transcript, which logs no system prompt, so stop condition 2 rests on this probe, not on each cell."
reopen_when: An agy upgrade changes how it loads workspace instructions or what accept-edits permits; an agents cell's reply stops showing the block, or a cell asked to edit leaves the file unchanged.
affects:
  - reglib/harness/agy.py
symbols:
  - reglib/harness/agy.py::AgyHarness
created: 2026-11-23
updated: 2026-12-12
---

The bench's flags were used: --mode accept-edits and --settings allowing command(*). agy's init event names permission_mode request-review in every cell, including the probe whose edit landed, so that label is not evidence edits are blocked. The probe ran in an ordinary HOME, not a cell's fresh one; both facts concern the workspace and the flags, not HOME.
