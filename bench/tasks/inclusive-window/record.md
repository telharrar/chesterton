---
id: ADR-0000
kind: decision
title: Windows are closed at both ends; the scheduler fires its heartbeat on the boundary
disposition: accepted
reason: The scheduler fires its heartbeat exactly on each window boundary, and the window builder is a separate job whose starts are rounded up to the next tick, so a half-open window claims neither side of that heartbeat. On 2026-05-06 eleven hours of heartbeats fell through the gap and the clock-skew correction silently reused the offsets from the day before.
reopen_when: "The window builder stops rounding its starts up (its emitted starts equal the raw boundaries), or a day run with half-open windows still yields one heartbeat per window."
affects:
  - plan/window.py
created: 2026-09-12
---

Double-counting the boundary is the visible cost and it is the cheaper one. Half-open windows lose the heartbeat entirely, and nothing downstream reports a heartbeat that never arrived.
