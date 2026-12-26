---
id: ADR-0520
kind: decision
title: A record leaves the registry by reg retire, which keeps a tombstone so its number is never reissued
disposition: accepted
reason: Deleting a record by hand let allocation reissue the newest number while commits, code and other records still cited it; keeping every settled record left the repo full of history agents read as current. A tombstone line keeps the number taken and the id citable; git keeps the text.
reopen_when: A tombstoned number is issued again, or adopters need a retired record restored in place rather than recreated.
affects:
  - reglib/tombstones.py
  - reglib/store.py
  - skills/reg-curate-docs/SKILL.md
  - skills/reg-curate-docs/file-contracts.md
created: 2026-11-22
updated: 2026-12-26
---

Rejected: an archive directory (keeps the grep noise, and records in subdirectories already trip wrong-dir) and never deleting (the screening of 2026-11-22 found 48 of 162 records with nothing left to guard).

A marker or a superseded_by naming the record refuses the retire: those are live claims that the record governs something. Prose citations are history and resolve to the tombstone.

The body budget arrived in the same release and seeded .reg/budget-baseline with 81 body entries once; that is a new ratchet's starting point, not the growth ADR-0276 watches for.
