---
id: TODO-0582
kind: deferred
title: No alert reaches the maintainer when an advisory names an action pinned by sha
disposition: done
reason: The scheduled advisory workflow checks each pinned action release and its tag because Dependabot alerts omit SHA pins (ADR-0588).
reopen_when: A pinned action's release has an advisory and no run of advisories.yml has failed on it, or the workflow is removed or disabled.
affects:
  - .github/workflows/*.yml
  - .github/action-advisories.py
  - tests/test_reg_workflows.sh
created: 2026-12-14
updated: 2026-12-26
---

The manual audit on 2026-12-14 found no advisory against the six pinned releases. GHSA-5xjx-3w67-w9x9 covered gh-action-pypi-publish through 1.14.2, one release below the 1.14.3 pin.

## Closed 2026-12-15

The owner asked for the fix; a scheduled CI step was chosen over Dependabot version updates, for the reasons ADR-0588 records. Its first local run, on 2026-12-15, found 13 pins over 6 releases, no advisory, and every tag naming its sha.
