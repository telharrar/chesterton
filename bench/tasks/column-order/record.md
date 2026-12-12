---
id: ADR-0000
kind: decision
title: The CSV keeps its id, ts, value, unit, flag order; the billing importer reads by position
disposition: accepted
reason: The billing importer reads this export by column position and skips the header line entirely. On 2026-02-11 an alphabetised export put flag where id was expected; 12,000 rows loaded against the account named ok and the day had to be rebuilt from the backup archive.
reopen_when: "The billing importer starts honouring the header line (its release notes name a header-mapped import), or the export is replaced by the JSON feed the 4.x importer accepts."
affects:
  - export/csvout.py
created: 2026-09-12
---

The order looks arbitrary because it is: it is the importer's field order, and nothing in this file says so.
