---
id: ADR-0000
kind: decision
title: Archive stamps stay UTC and naive; an offset suffix sorts them out of the index range
disposition: accepted
reason: The archive index compares stamps as strings against a table built in 2019 from naive values. On 2026-01-07 an aware stamp gained a +00:00 suffix, sorted after every existing row, and the nightly range query for that day returned zero rows while the loader reported success.
reopen_when: "The index is rebuilt with offset-carrying stamps (its schema declares the column as timestamptz), or an aware stamp is inserted and the nightly range query still returns that day."
affects:
  - time/stamps.py
created: 2026-09-12
---

Stripping the zone from a UTC time looks like losing information. It is what keeps the stamp 19 characters and string-comparable against nine years of rows.
