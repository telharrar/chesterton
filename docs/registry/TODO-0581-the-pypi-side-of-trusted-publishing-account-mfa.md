---
id: TODO-0581
kind: deferred
title: The PyPI side of trusted publishing, account MFA and recovery have not been checked against this workflow
disposition: open
reason: Only the owner can see PyPI's settings. ADR-0569 states the trusted publisher as project chestertons-fence, repository telharrar/chesterton, workflow publish.yml, environment pypi; nothing here has read that back, nor whether an older publisher or token still exists.
reopen_when: Closed when the owner has confirmed, privately, the publisher mapping, that no other publisher or API token remains, and that MFA and recovery are set, recording pass, gap or unknown for each and never the recovery material.
affects:
  - .github/workflows/publish.yml
created: 2026-12-13
---

TODO: what is missing, what it blocks, what closing it takes.
