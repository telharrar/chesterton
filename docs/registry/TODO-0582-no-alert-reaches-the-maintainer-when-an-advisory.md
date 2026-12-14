---
id: TODO-0582
kind: deferred
title: No alert reaches the maintainer when an advisory names an action pinned by sha
disposition: open
reason: GitHub raises Dependabot alerts for Actions only on refs that use semantic versioning, not on sha pins, and ADR-0576 pins every external action by sha. Nothing else looks, so an advisory against a pinned action is found only by someone checking by hand.
reopen_when: Closed when something that runs unprompted would surface an advisory against a pinned action (Dependabot version updates for github-actions, or a CI step that queries the advisory database for each pin), or GitHub alerts on sha pins itself.
affects:
  - .github/workflows/*.yml
created: 2026-12-14
updated: 2026-12-14
---

GitHub's docs, About Dependabot alerts, Limitations: "For GitHub Actions, alerts are only generated for actions that use semantic versioning, not SHA versioning." The dependency graph also still lists the workflows as they stood before the pins (publish.yml as `pypa/gh-action-pypi-publish` `release/v1`, without the artifact actions).

By hand, for each pin's release comment: `gh api "advisories?ecosystem=actions&affects=OWNER/REPO@X.Y.Z"`. On 2026-12-14 none of the six pins had an advisory. GHSA-5xjx-3w67-w9x9 covers gh-action-pypi-publish up to 1.14.2, one below the 1.14.3 pin.

Dependabot version updates move a sha pin and its same-line `# vX.Y.Z` comment together, but they open a branch, so each still lands as a release commit on main (ADR-0579), and scheduled refreshes stay apart from security fixes as the 2026-12-13 brief asks. Choosing between that and a CI step is the owner's call.
