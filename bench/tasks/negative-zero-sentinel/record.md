---
id: ADR-0000
kind: decision
title: The logger's -0 is a disconnected source, not a zero; it must stay MISSING
disposition: accepted
reason: The XR-7 metrics logger writes a literal -0 for a source that is disconnected and 0.0 for a true zero. On 2026-04-18 source 3 was disconnected for a whole day; folding -0 into 0 fed 41 fake zeros into the mean and the error-rate report passed at 0.02 percent instead of failing.
reopen_when: "The XR-7 logger stops emitting -0 for a disconnected source (a day with a source unplugged yields no -0 field), or the export gains the per-source status column its 4.x note promises."
affects:
  - parse/values.py
created: 2026-09-12
---

The branch reads as a pointless special case for a value that is already zero. It is the only signal that the source was not connected.
