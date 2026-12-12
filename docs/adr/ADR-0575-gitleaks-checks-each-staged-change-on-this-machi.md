---
id: ADR-0575
kind: decision
title: gitleaks checks each staged change on this machine, since GitHub's generic secret scanning needs a paid plan
disposition: accepted
reason: GitHub's free secret scanning and push protection cover known providers' tokens only. Its generic patterns and validity checks come with Secret Protection, for organisations on a paid plan, and enabling them on this personal repository was accepted and left off. gitleaks in pre-commit adds its own rules before a commit is made.
reopen_when: The repository moves to an account where GitHub's generic patterns can be enabled, or gitleaks blocks a commit on something that is not a secret often enough to be skipped.
affects:
  - .pre-commit-config.yaml
created: 2026-12-12
---

The hook runs gitleaks v8.30.1 on staged changes at the `pre-commit` stage. pre-commit builds it from source and fetches Go when it is not installed.

Checked 2026-12-12:

- A scan of the full history and the working tree found nothing.
- In a scratch clone, a staged fake GitHub token blocked the commit.
- A plain `db_password = "..."` line did not. gitleaks catches tokens with a known shape, and a generic key only when a keyword and enough randomness line up.

CI runs the commit-stage hooks with `--all-files`. Nothing is staged there, so the hook passes without scanning.
