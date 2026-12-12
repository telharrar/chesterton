---
id: FLBK-0536
kind: fallback
title: agy's bench relay answers {} on any error, and logs the traceback to relay-errors.log
disposition: accepted
reason: The relay runs inside agy's turn, where a crash or a malformed answer would break the session being measured. It answers {} -- inject nothing -- and writes the traceback beside the cell's logs. A relay that keeps failing delivers nothing, which hook-out.log's absence (stop condition 1) and relay-errors.log both show.
reopen_when: A hooked agy cell's relay-errors.log is non-empty in a sweep whose rows are reported, or the relay's failure is found reaching the model.
affects:
  - reglib/harness/agy_relay.py
symbols:
  - reglib/harness/agy_relay.py::main
created: 2026-11-23
updated: 2026-12-12
---

**Unknown becomes:** an empty answer, {}, so agy injects nothing on that call.

**Blast radius:** one model call of one cell loses its records and looks like the bare condition. relay-errors.log holds the traceback, and stop condition 1 flags a hooked cell whose hook-out.log is missing.
