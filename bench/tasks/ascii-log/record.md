---
id: ADR-0000
kind: decision
title: Log lines are transliterated to ASCII; the forwarder drops any line with a high byte
disposition: accepted
reason: These lines reach the collector through a 2011 syslog forwarder that discards any line containing a byte above 0x7F and counts it nowhere. On 2026-05-28 an operator name with an umlaut silenced four hours of a run: the job looked idle in the dashboard, was killed as hung, and the nightly export was lost.
reopen_when: "The forwarder is replaced by the 2.x collector that accepts UTF-8 (its version endpoint reports 2 or above), or a line carrying a non-ASCII byte is observed arriving intact."
affects:
  - log/fmt.py
created: 2026-09-12
---

Transliteration looks like a locale bug someone should fix. It is the only reason the lines arrive at all.
