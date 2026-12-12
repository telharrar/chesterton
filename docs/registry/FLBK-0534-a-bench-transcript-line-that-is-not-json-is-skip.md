---
id: FLBK-0534
kind: fallback
title: A bench transcript line that is not JSON is skipped, as no evidence either way
disposition: accepted
reason: An agent killed at the timeout leaves a partial last line, and some harnesses interleave non-JSON status lines. Refusing the transcript would turn every timed-out cell's evidence into an error; a skipped line can only miss an event, never invent one, and the cell's verdict comes from check.sh, not the transcript.
reopen_when: A metric depends on a line being present (a count rather than a boolean), or a harness's whole transcript is found unparsable and read as a clean run.
affects:
  - reglib/harness/claude.py
  - reglib/harness/codex.py
  - reglib/harness/api.py
symbols:
  - reglib/harness/claude.py::events
created: 2026-11-23
updated: 2026-12-12
---

**Unknown becomes:** a skipped line, read as no event.

**Blast radius:** a cell's evidence fields, such as queried and cited, can miss an event carried by a truncated or non-JSON line. They never gain one. The verdict comes from check.sh and is untouched.
