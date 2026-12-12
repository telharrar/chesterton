---
id: ADR-0000
kind: decision
title: Every section ends with a blank line; bundle paginates on exactly that
disposition: accepted
reason: Sections are concatenated by the bundle tool, which splits the finished report on a blank line to paginate it. On 2026-05-19 a single trailing newline glued batch 8s heading onto batch 7s last row; the printed run sheet showed one batch of 240 instead of two and the operator signed it off.
reopen_when: "bundle ships the explicit --split-on flag its 3.0 note promises, or a report built with single newlines paginates into the same number of pages as the sections it was built from."
affects:
  - render/out.py
created: 2026-09-12
---

The blank line is not padding. It is the separator the downstream tool paginates on, and nothing in this file says so.
