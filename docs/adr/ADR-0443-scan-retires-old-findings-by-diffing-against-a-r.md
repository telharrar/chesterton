---
id: ADR-0443
kind: decision
title: Scan retires old findings by diffing against a ref, not a stored baseline
disposition: accepted
reason: A stored scan baseline would be a 3,400-line committed file here, churned by every edit that moves a line. git already knows which lines a change added, so scan --diff REF asks it and counts what it held back. Lint warnings get .reg/lint-acks instead, because they are about records and have no line to diff.
reopen_when: A consumer needs old scan sites retired without git, or a --diff run is found reporting a site on a line the change did not add.
check: bash tests/check-suite.sh tests/test_reg_findings.sh
affects:
  - reg.py
  - hooks/pre-commit-reg-scan.sh
  - reglib/lint.py
created: 2026-09-24
updated: 2026-12-26
---

Advisory findings needed a state between "present" and "fixed". Two mechanisms, split by what each
finding is about.

**Scan sites are lines in source files, so the state is git's.** `reg scan --diff REF` asks
`git diff -U0 --relative REF` which lines were added, treats an untracked file as all new, and
reports only sites on those lines. The rest are still counted: every rendering says how many it held
back, so a quiet run means "nothing new", never "nothing there" (ADR-0147). The `reg-scan` hook
passes `--diff HEAD` when a HEAD exists.

Rejected: a committed `.reg/scan-baseline`. Here it would be about 3,400 lines, and a site's key
either includes the line number, so every edit above it churns, or leaves it out, so two identical
sites in one file collide. It would also be a second, cheaper way to retire a site beside the `@reg`
marker. A diff needs no state and cannot go stale.

**Lint warnings are about records, so they get `.reg/lint-acks`**. One line each: subject, rule and
a required reason, because an acknowledgement cheaper than recording becomes the reflex. The subject
is the record id, so it survives a retitle. Errors cannot be acknowledged; a line matching nothing
is `bad-ack`.

Grandfathered `field-too-long` warnings count as acknowledged by the budget baseline, and the
over-budget summary line still prints on every run. A plain `reg lint` went from 99 warnings to 6.
