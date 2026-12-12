---
id: ADR-0248
kind: decision
title: Hook retrieval is open-first, live-risk-second, newest-first within each
disposition: accepted
reason: for_path sorted ascending by number, so the OLDEST record in a file was detailed first and the newest was whatever a spent budget dropped -- backwards for retrieval, where recency is the best single proxy for relevance to the edit being made. The order was never recorded, so nothing said whether ascending was a decision or an accident.
reopen_when: for_path stops sorting newest-first within a tier.
check: "! bash tests/test_reg_hook_budget.sh 2>&1 | grep 'newest first' >/dev/null"
affects:
  - reglib/store.py
  - reg.py
created: 2026-09-10
updated: 2026-11-22
---

`Store.for_path` sorts `(not is_open, not is_live_risk, -number)`: open, then
decided-but-still-degrading, then settled, newest first within each.

The old key `(not is_open, number)` detailed the oldest record first and let a spent budget drop
the newest. The hook fires because a file is being edited now; the most recent decision about it
is likeliest to bear on the edit, the oldest likeliest to be absorbed already.

The live-risk tier ranks above settled records because an `accepted` fallback or assumption is a
degradation still present on purpose, which changes what the next edit should do.

Rejected: sorting by `created`. The repo-wide, monotonic number is the creation order; `created`
is hand-editable, can be absent from an import, and ties within a session.

Newest-first is affordable because `hook_hide_dispositions` moves `superseded`, `eliminated`,
`done` and `wontfix` into the tail; otherwise closed records would push live ones past the cap.
`reg query --file` shows every record, in the same order.

**A truncated path rotates.** On a 281-record registry at the 4000-byte default, a file anchoring
21 records got the same five detailed on every edit; 16 were never read. So the hook keeps, per
session and path, the ids it has detailed (`/shown:<path>` in the state file) and leaves them out
of later fills. A record added later leads.  Rejected: folding the shown set into the delivery signature, which would lose the header
on a path merely revisited.
