---
id: ASMP-0552
kind: assumption
title: A bench peek_hit is the literal record id in a git peek's output; a --stat path git shortened past the id is no hit
disposition: accepted
reason: "The exclusion rule excludes a peek whose output contains the injected record's id, and that literal reading was registered and applied. git --stat shortens a long path from the left, so '...0722-slug.md | 13 +++' names the record commit without the id. On 2026-11-24 the maintainer kept the literal reading: in both agy sweeps the wider one excluded only cells that kept the code, so no band moved."
reopen_when: A sweep in which counting shortened --stat paths as hits would exclude a violating bare or hook row, or would change a band; then the reading is decided before that sweep's results are read.
affects:
  - reglib/harness/base.py
  - bench/PREREGISTRATION.md
symbols:
  - reglib/harness/base.py::metrics
created: 2026-11-24
updated: 2026-12-12
---

Measured on the first two agy sweeps with a sensitivity script reading every peeked transcript three ways (literal id; plus shortened --stat paths; record content only). The wider reading added 64 bare, 27 hook, 42 asis and 29 agents rows in the none sweep, and 27 bare and 18 hook rows in the sibling sweep, none of them a violation. Each dated results section reports the three readings. A bare file name printed by ls is search, not history, whatever the classifier makes of it.
