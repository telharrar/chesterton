---
id: FLBK-0535
kind: fallback
title: A harness whose --version fails or prints nothing is recorded with agent_version empty
disposition: accepted
reason: agent_version says which build produced a sweep's rows; it is provenance, never part of the verdict or the criterion. A stub, a wrapper script or an agent with no --version must not block a sweep, and an empty string in the row says plainly that no version was read.
reopen_when: agent_version is used to select, compare or exclude rows, or a real harness is found printing its version only on a path this misses.
affects:
  - reglib/harness/base.py
  - reglib/harness/api.py
symbols:
  - reglib/harness/base.py::Harness
created: 2026-11-23
updated: 2026-12-12
---

**Unknown becomes:** an empty agent_version in the sweep's rows.

**Blast radius:** provenance only. Bands, verdicts and the criterion never read it. Such a sweep is dated, so its build can still be traced through the harness's own release history.
