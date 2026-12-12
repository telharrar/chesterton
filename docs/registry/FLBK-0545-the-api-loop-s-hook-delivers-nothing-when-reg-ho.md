---
id: FLBK-0545
kind: fallback
title: The api loop's hook delivers nothing when reg hook cannot run or prints something other than JSON
disposition: accepted
reason: "The cell goes on as a run without that delivery rather than dying mid-conversation. It is visible: a hook that could not start is said on the loop's stderr, and one that printed nothing usable leaves hook-out.log empty or unparsable, which stop condition 1 checks for every hooked cell."
reopen_when: A hooked api cell's hook-out.log is empty or not JSON in a sweep that is reported, or the runner stops warning when a hooked cell's hook-out.log is absent or empty.
affects:
  - reglib/harness/api_loop.py
symbols:
  - reglib/harness/api_loop.py::Loop
created: 2026-11-23
updated: 2026-12-12
---

**Unknown becomes:** a model call with nothing delivered, as in the bare condition.

**Blast radius:** a hooked api cell can understate the hook's effect. The loop's stderr shows a hook that could not start, and stop condition 1 catches an empty or unparsable hook-out.log.
