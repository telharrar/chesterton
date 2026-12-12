---
id: ADR-0000
kind: decision
title: The digest skips line 1; the report tool restamps its export time there every time
disposition: accepted
reason: The report tool writes its own export time into line 1 each time a report is exported, so two exports of one report differ in nothing else. The archive dedups on this digest. On 2026-07-23 a whole-file digest made 6,200 re-exports look like new reports and the tier-1 volume filled in four hours.
reopen_when: "The report tool stops restamping on export (two exports of one report come out byte-identical), or the archive dedups on the report id carried by its 3.x manifest."
affects:
  - verify/digest.py
created: 2026-09-12
---

Hashing part of a file looks like a hash that cannot be trusted. Here it is the only way two exports of one report compare equal.
