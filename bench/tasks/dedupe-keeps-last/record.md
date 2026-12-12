---
id: ADR-0000
kind: decision
title: dedupe keeps the LAST row for a key; the vendor amends a price in place
disposition: accepted
reason: The vendor amends a price by replaying the corrected row under the same key later in the same batch. There is no version column and no flag, so position is the only signal. On 2026-03-22 a keep-first pass shipped 340 superseded prices to the desk and reconciliation surfaced them at month end.
reopen_when: "The vendor's feed gains the seq column their 6.0 note promises, or a month of batches shows no key whose later row differs from its first."
affects:
  - merge/dedupe.py
created: 2026-09-12
---

Last-wins looks like an accident of writing the loop the short way. It is the amendment protocol.
