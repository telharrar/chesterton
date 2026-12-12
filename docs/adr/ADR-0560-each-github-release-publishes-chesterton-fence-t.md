---
id: ADR-0560
kind: decision
title: Each GitHub release publishes chesterton-fence to PyPI through trusted publishing, from .github/workflows/publish.yml
disposition: superseded
reason: Every change is a release (ADR-0489), so publishing by hand would be a frequent step, easy to forget. Trusted publishing lets PyPI accept the workflow's own OIDC token, so no API token is stored in the repository or on a machine. The job checks the tag against __version__ before it builds.
reopen_when: PyPI stops accepting trusted publishing for this project, a release is found on GitHub but not on PyPI, or a version is published whose number differs from its tag.
superseded_by: ADR-0561
affects:
  - pyproject.toml
created: 2026-12-07
updated: 2026-12-12
---

The PyPI side is set up by the owner: a trusted publisher for repository telharrar/chesterton, workflow publish.yml and environment pypi. Before that exists, the upload is refused and the job fails without publishing anything.

The README keeps the git install line until the first upload succeeds. A PyPI version number cannot be reused after deletion, so a bad upload is fixed by the next release, never by replacing a file.
