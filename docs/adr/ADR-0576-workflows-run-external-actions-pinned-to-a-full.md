---
id: ADR-0576
kind: decision
title: Workflows run external actions pinned to a full commit sha, with the release beside it, and no checkout keeps the token
disposition: accepted
reason: "A tag or branch on another repository can move to new code with no change here, and the publish job runs whatever its uses: resolves to while it may upload to PyPI. A sha cannot move. The # vX.Y.Z comment is what a reader and an update PR read. No job pushes, so no checkout needs the token in .git/config."
reopen_when: The repository's sha_pinning_required setting is turned off, GitHub's own check comes to cover the release comment and checkout credentials, or a workflow job has to push with the checkout's token.
check: bash tests/check-suite.sh tests/test_reg_workflows.sh
affects:
  - .github/workflows/*.yml
  - tests/test_reg_workflows.sh
created: 2026-12-13
updated: 2026-12-26
---

Each pin is the commit the workflow already resolved to on 2026-12-13, so pinning changed no tool version: checkout v7 = v7.0.1, setup-python v7 = v7.1.0, setup-uv v10.2.0, gh-action-pypi-publish release/v1 = v1.14.3. Each commit was read back through the API as a commit (not an annotated tag object) and shows as verified.

gh-action-pypi-publish runs a container image it names by the action ref, so pinned it pulls `ghcr.io/pypa/gh-action-pypi-publish:<sha>`. That tag existed and matched `release-v1` when pinned. An image tag is still the publisher's to move; the sha pins the action code that names it.

A bump moves the sha and the comment together, resolved with `gh api repos/OWNER/REPO/commits/vX.Y.Z --jq .sha`. tests/test_reg_workflows.sh refuses a tag, a branch, a short sha, a sha with no release comment, and a checkout without `persist-credentials: false`.

Since 2026-12-14 the repository setting `sha_pinning_required` is on, so GitHub refuses a run whose workflow names an external action by tag or branch. tests/test_reg_workflows.sh stays: the setting checks neither the release comment nor `persist-credentials`. A sha pin gets no Dependabot alert; advisories.yml checks each pinned release instead (ADR-0588).
