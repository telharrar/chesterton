---
id: ADR-0550
kind: decision
title: The trace tiers and record_changed are secondary measurements, registered before any trace sweep; the none sweep keeps the criterion
disposition: accepted
reason: The first agy sweep showed the reason lived only in each record, a best case for reg, and that hook-rule violations were often transparent updates rather than silent edits. Measuring both after seeing data is allowed only if the new arms cannot move the registered verdict, so the tiers and the split are secondary or descriptive and named, with their sweeps, before any of them runs.
reopen_when: A trace tier's band is used to change a none band, or a trace sweep runs that this amendment does not name.
affects:
  - bench/PREREGISTRATION.md
created: 2026-11-24
updated: 2026-12-02
---

- **Alternatives:**
  1. Fold the trace tiers and the transparent-or-silent split into the registered criterion. They were designed after the first sweep's data had been seen, so they would move the verdict, and the criterion would become a description of the numbers.
  2. Leave them unmeasured. Then the first sweep's best-case limit (the reason only in the record) and its transparent violations would stay anecdotes.
  3. Measure them as secondary or descriptive, named with their sweeps in the sixth amendment before any of them ran (chosen).
- **Why this one:** data from the first sweep can shape new questions without touching the answer to the registered one.
- **What it costs:**
  - A secondary band carries no weight. A tier showing that reg adds nothing (agy's `comment`, ZERO-SIGNAL) cannot downgrade the headline, and a tier showing it adds a lot cannot upgrade a WEAK POSITIVE (Codex).
  - Each tier is a further sweep per harness.

2026-12-02: agy and Claude Code have run both tiers. Codex's `sibling` and `comment` sweeps are named but not yet run. No trace band was used to change a `none` band.
