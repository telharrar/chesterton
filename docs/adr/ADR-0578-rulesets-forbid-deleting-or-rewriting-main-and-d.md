---
id: ADR-0578
kind: decision
title: Rulesets forbid deleting or rewriting main and deleting or moving a v* tag, with no bypass
disposition: accepted
reason: "Consumers install the newest v* tag, and the publish job accepts a release only if its commit is on main. Both mean something only if main cannot be rewritten and a published tag cannot be moved to other code. A second approver is not required: there is no second maintainer."
reopen_when: A second maintainer joins, a release has to come from a branch other than main, or a ruleset is found blocking the creation of a new v* tag.
affects:
  - .github/workflows/publish.yml
created: 2026-12-13
---

Applied by the maintainer's decision on 2026-12-13, read back through `gh api repos/telharrar/chesterton/rules/branches/main` and `.../rulesets`:

- **29415499** (branch, active): `refs/heads/main`, rules `deletion` and `non_fast_forward`.
- **29415501** (tag, active): `refs/tags/v*`, rules `deletion`, `non_fast_forward` and `update`. Creating a new tag is not restricted, so the release steps in AGENTS.md are unchanged; the first push of a new tag after this date is what confirms it.

Neither has a bypass actor, the owner included. Squashing history (done at v0.5.9, v0.21.0 and v0.25.2 by recreating the repository) is now a deliberate act: disable ruleset 29415499 first, or recreate the repository and re-apply both. Required status checks are not configured: they would need a stable check that runs on every push, and direct pushes to main are the release process (ADR-0489).
