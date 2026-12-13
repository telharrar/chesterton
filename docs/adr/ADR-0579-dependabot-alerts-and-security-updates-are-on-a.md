---
id: ADR-0579
kind: decision
title: Dependabot alerts and security updates are on; a bot's update lands as a normal release commit on main, never merged as proposed
disposition: accepted
reason: Build tools, the mcp extra, CI tools and the pinned actions can all carry a vulnerability even though reg has no runtime dependency. Alerts say so; an update PR is a branch, and every change here ships as its own release commit on main (ADR-0489), tested by the CI matrix.
reopen_when: Dependabot is paused or disabled, alerts stop covering uv.lock or the workflows, or a release is found that merged a bot's update untested.
affects:
  - pyproject.toml
  - uv.lock
  - .github/workflows/*.yml
created: 2026-12-13
---

Enabled on 2026-12-13 by the maintainer's decision (`vulnerability-alerts` 204, `automated-security-fixes` enabled, not paused). Version updates on a schedule are not configured: urgent fixes and routine refreshes stay separate, and an action's sha pin (ADR-0576) moves only with its release comment.

Not covered by Dependabot: the `pip install` lines in ci.yml (pre-commit, the mcp SDK) and the `rev:` tags in .pre-commit-config.yaml, which are refreshed by hand.

On an alert or a PR: tell a runtime dependency (none today) from a build, action or developer-only tool, apply the change in a release commit on main, and close the bot's PR.
