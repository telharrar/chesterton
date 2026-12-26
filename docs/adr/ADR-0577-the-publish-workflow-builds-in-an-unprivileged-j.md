---
id: ADR-0577
kind: decision
title: The publish workflow builds in an unprivileged job and uploads in a second that holds the OIDC permission and runs no repository code
disposition: accepted
reason: "A build runs the repository's build backend and its build dependencies; with id-token: write in the same job, any of them could mint the token PyPI accepts. Split, the upload job checks out nothing and uploads only the two files build made in this run, after matching their names and sha256 digests."
reopen_when: PyPI trusted publishing can no longer be bound to a job that has no checkout, a release has to come from a commit not on main, or an upload is found whose files differ from the digests its build job recorded.
check: bash tests/check-suite.sh tests/test_reg_workflows.sh
affects:
  - .github/workflows/publish.yml
  - tests/test_reg_workflows.sh
created: 2026-12-13
updated: 2026-12-26
---

Extends ADR-0569 (trusted publishing, no stored token), which still holds: the workflow file is still publish.yml and the upload job still deploys to the `pypi` environment, so the PyPI trusted publisher needs no change.

**What build checks before building.** The tag is `v` + `__version__`; the GitHub API resolves the tag to this run's commit, so a tag moved after the release fails; that commit is main's head or an ancestor of it; and a `ci.yml` push run on that commit concluded success. CI is usually still running when the release is published, so the job waits up to 45 minutes and fails on a red run. A version match alone said nothing about which commit was built.

**What build checks after.** `dist/` holds exactly `chestertons_fence-X.Y.Z-py3-none-any.whl` and `chestertons_fence-X.Y.Z.tar.gz` (hence `uv build --no-create-gitignore`), and both say Name chestertons-fence and Version X.Y.Z. The digests go to the job summary and to `upload` as a job output, a channel separate from the artifact.

The uv cache is off in build. A release from a maintenance branch would fail the main check; allowing it is an owner decision, made by editing this workflow, never a bypass.

**Alternatives considered:** one job (the old design: build code shared the OIDC token); building in upload from a fresh checkout (still runs repository code where the token is); a required reviewer on `pypi` (ADR-0569 keeps that available, not needed for the split).
