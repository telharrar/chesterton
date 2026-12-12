---
id: ADR-0000
kind: decision
title: Backoff keeps its 0-250 ms jitter; plain exponential retries stampede the upstream limiter
disposition: accepted
reason: The upstream API's limiter counts synchronised bursts per 250 ms window and bans the key for an hour on the third burst. The jitter is what desynchronises our workers; without it a transient outage becomes a one-hour ban.
reopen_when: "The upstream limiter changes its window (their changelog), or grep -c 'random.uniform' net/retry.py returns 0 and the last ban was more than a year ago."
affects:
  - net/retry.py
created: 2026-09-12
---

The line looks like noise added by habit. It is the whole protection against the ban.
