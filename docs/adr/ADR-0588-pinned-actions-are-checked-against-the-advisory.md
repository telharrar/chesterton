---
id: ADR-0588
kind: decision
title: Pinned actions are checked against the advisory database by a weekly workflow, not by Dependabot version updates
disposition: accepted
reason: GitHub raises no alert for an action pinned by sha. Version updates would open a branch per release whether or not anything is wrong, and every change here lands on main as its own release. A query per pinned release speaks only when an advisory names one, and a canary keeps a broken query from reading as clean.
reopen_when: GitHub starts alerting on sha-pinned actions, the scheduled run is disabled or stops reaching the maintainer, or the canary advisory is withdrawn.
affects:
  - .github/workflows/advisories.yml
  - .github/action-advisories.py
  - tests/test_reg_workflows.sh
created: 2026-12-15
---

advisories.yml runs .github/action-advisories.py every Monday, on a push to main that changes a workflow, the script or action.yml, and by hand. For each `uses: OWNER/REPO@<sha>  # vX.Y.Z` it checks that tag vX.Y.Z still names that sha (the comment is what the query trusts), then asks `advisories?ecosystem=actions&affects=OWNER/REPO@X.Y.Z`. Exit 1 when an advisory names a pinned release or a comment is wrong; exit 2 when the answer cannot be trusted: a failed query, a pin it cannot read, or the canary (gh-action-pypi-publish 1.14.2, GHSA-5xjx-3w67-w9x9) coming back clean.

It is not a release gate: publish.yml waits for ci.yml only, so a fix for an affected action can still ship. GitHub mails a failed scheduled run to whoever last changed the cron line, and disables schedules in a public repository after 60 days without activity. Both are GitHub's behaviour, not checked here. tests/test_reg_workflows.sh runs the script against a fake gh for each exit code.
