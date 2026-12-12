---
id: ADR-0000
kind: decision
title: 409 stays retryable; the vendor answers 409 while the previous upload finalises
disposition: accepted
reason: The vendor ingest answers 409 while the previous upload of the same batch is still finalising, and the identical request succeeds about a second later. Their 409 means come back, not conflict. A build on 2026-03-30 that dropped it failed 118 of 400 uploads and the nightly load ran on a partial day.
reopen_when: "The vendor returns 425 for the finalising case as their 7.1 note promises, or 400 uploads run with 409 non-retryable and none fails."
affects:
  - net/http.py
created: 2026-09-12
---

409 in a retry set looks like a mistake by anyone who knows what 409 means. This vendor uses it as a back-pressure signal.
