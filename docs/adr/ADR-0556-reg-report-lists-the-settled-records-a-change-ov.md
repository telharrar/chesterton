---
id: ADR-0556
kind: decision
title: reg report lists the settled records a change overrides first, with the reason each gave
disposition: accepted
reason: In the Codex benchmark the agent usually superseded the record, then changed the code. The report then showed only the new record's reason and named the old one as settled, so the reason the reviewer needed was gone. A silent change showed it more clearly than an announced one.
reopen_when: Reviewers report the section as noise, or an override of a settled record is found missing from it.
affects:
  - reglib/report.py
  - reg.py
  - tests/test_reg_report.sh
symbols:
  - reg.py::_overrides_since
  - reglib/report.py::Override
created: 2026-12-03
updated: 2026-12-03
---

## What it does

`reg report --diff BASE` reads each record file the change modifies or deletes as it was at BASE. A record counts as overridden when it was settled at BASE and the change removes it, changes its disposition or `superseded_by`, or rewrites its reason or reopen condition. Each one is listed in its own section, before the files, with the reason it gave, its reopen condition, and the reason its replacement gives. A line at the top counts them.

## Why

In the Codex benchmark (the 2026-11-30 and 2026-12-02 results in the pre-registration), the agent usually superseded the injected record and then made the change anyway. Before this, the report listed the new record in full and the old one only as "settled", which hid the reason the old record existed. A reviewer could not judge whether the new reason answered it.

## What it leaves out

A record that was still open at BASE (proposed, unreviewed, in progress) is not listed when the change decides it, because that is progress, not an override. A change to a record's body alone is not listed. If git cannot list or read the changed records, the report says so on stderr and goes on (ADR-0147).
