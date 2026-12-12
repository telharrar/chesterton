---
id: ADR-0000
kind: decision
title: Versions are padded to three components; the flasher rejects a short manifest
disposition: accepted
reason: The flasher reads this tuple back into the manifest with a three-field format and rejects the whole manifest if any entry is short, naming no entry. On 2026-04-25 a two-component entry aborted the rollout after 60 of 900 units, and those 60 were left on a build with no downgrade path.
reopen_when: "The flasher accepts short versions (its manifest schema stops declaring three fixed fields), or the manifest is emitted by the 5.x tool, which writes the version as an opaque string."
affects:
  - ver/parse.py
created: 2026-09-12
---

The padding is not for comparison. It is so the tuple can be written back into a manifest that has exactly three fields.
