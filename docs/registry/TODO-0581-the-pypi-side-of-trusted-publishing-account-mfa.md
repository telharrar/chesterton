---
id: TODO-0581
kind: deferred
title: The PyPI side of trusted publishing, account MFA and recovery have not been checked against this workflow
disposition: done
reason: Only the owner can see PyPI's settings. ADR-0569 states the trusted publisher as project chestertons-fence, repository telharrar/chesterton, workflow publish.yml, environment pypi; nothing here has read that back, nor whether an older publisher or token still exists.
reopen_when: The PyPI trusted publisher, the workflow file name or the pypi environment changes, a PyPI API token or second publisher is added, or PyPI account access changes hands.
affects:
  - .github/workflows/publish.yml
created: 2026-12-13
updated: 2026-12-14
---

## Closed 2026-12-14

The owner checked PyPI privately: the trusted publisher names chestertons-fence, telharrar/chesterton, publish.yml and environment pypi; no other publisher or API token remains; MFA and recovery are set. Pass on every item. 0.27.5 uploaded through that publisher from the split workflow (ADR-0577), and PyPI's digests match the build job's.
