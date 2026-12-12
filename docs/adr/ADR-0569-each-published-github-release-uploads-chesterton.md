---
id: ADR-0569
kind: decision
title: Each published GitHub release uploads chestertons-fence to PyPI through trusted publishing, with no stored token
disposition: accepted
reason: Every change is a release (ADR-0489), so a hand upload would be a frequent step, easy to forget. Trusted publishing lets PyPI accept the workflow's own OIDC token for the pypi environment, so no API token is stored in the repository or on a machine. A PyPI version can never be replaced, so the job checks the tag against __version__ before it builds.
reopen_when: PyPI or GitHub stop supporting trusted publishing, an upload is found that no published release started, or a release has to be withdrawn from PyPI.
supersedes:
  - ADR-0561
affects:
  - .github/workflows/publish.yml
  - pyproject.toml
created: 2026-12-12
---

Decided by the maintainer on 2026-12-12, once the repository was public and the benchmark material kept only run metadata about the repositories it ran in (ADR-0562). This reopens ADR-0561.

**How it runs.** .github/workflows/publish.yml runs on a published release. It checks that the tag is v plus __version__, builds the sdist and the wheel with uv build, and uploads both with pypa/gh-action-pypi-publish. PyPI's trusted publisher names project chestertons-fence, repository telharrar/chesterton, workflow publish.yml and environment pypi. The pypi environment only deploys from tags matching v*, and it has no required reviewer: the tests gate every commit on main, and an approval click per release would mostly be a pause.

**Alternatives considered:**

- **An API token in a repository secret.** It works from any workflow, and a leaked token uploads anything until revoked.
- **Uploading by hand.** One more step per release, done often and sometimes forgotten.
- **A required reviewer on the pypi environment.** Kept available: it is one setting if an upload ever needs a second look.
