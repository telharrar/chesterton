---
id: ADR-0478
kind: decision
title: superseded_by holds one id; a record narrowed a second time is replaced whole by one consolidating decision
disposition: accepted
reason: "A record narrowed by several decisions can be read only by reading all of them, which is the drift reg exists to prevent; one slot makes the second narrowing the moment to consolidate. A second narrower is not invisible meanwhile: reg refs lists it under cited by. A list-valued superseded_by would change lint's cycle check, the hook, render, import and the schema for a rare case."
reopen_when: A case arises where two narrowings must stay separately revisable and a consolidating decision would merge what should not be merged, or reg refs stops listing body citations.
check: bash tests/check-suite.sh tests/test_reg_refs.sh
affects:
  - reglib/record.py
symbols:
  - reglib/record.py::supersede
created: 2026-09-27
updated: 2026-12-26
---

Closes TODO-0474 as by design. The instance that raised it, ADR-0270 narrowed by ADR-0469 (the formal partial successor) and by ADR-0470 (cited), is visible in full through `reg refs ADR-0270`. If a third narrowing of ADR-0270 arrives, write one decision that states the whole current rule and supersede ADR-0270 with it.
