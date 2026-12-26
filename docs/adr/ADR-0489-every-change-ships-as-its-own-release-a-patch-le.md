---
id: ADR-0489
kind: decision
title: "Every change ships as its own release: a patch-level bump of __version__, a CHANGELOG section and a tag"
disposition: accepted
reason: Consumers pin a tag, in a submodule, a pre-commit rev or a uv tool install, so a change under Unreleased is one nobody can pin. Bumping only on big releases left them choosing between an old tag and an unnamed commit. Nothing compares the number, so ADR-0313 still holds.
reopen_when: A change lands on main without its own version bump, tag and GitHub release, or release overhead leads to changes being batched under Unreleased again.
affects:
  - reg.py
  - CHANGELOG.md
  - tests/test_reg_version_refs.sh
  - AGENTS.md
  - .claude-plugin/plugin.json
  - README.md
  - .pre-commit-hooks.yaml
created: 2026-10-02
updated: 2026-12-26
---

The steps for a change, also listed in `AGENTS.md` so every agent session loads them:

1. Bump the patch level of `__version__` in `reg.py`. A minor bump is for a change in what reg
   does that a user has to learn. A major bump stays tied to the record schema, which
   `reg --version` prints separately.
2. Add a `## [X.Y.Z] - <date>` section to the CHANGELOG, plus its link reference at the bottom.
3. Update the tags in the README. `tests/test_reg_version_refs.sh` fails until every `@v`,
   `--branch v` and `rev: v` in the README and `.pre-commit-hooks.yaml` matches, along with the
   README's Status line, the CHANGELOG section and the version in .claude-plugin/plugin.json (ADR-0523).
4. Tag the commit `vX.Y.Z` once it is on `main`.
5. Push `main` and the tag, then publish a GitHub release titled `Chesterton X.Y.Z` with the
   version's CHANGELOG section as its notes.

Rejected: keeping `[Unreleased]` and cutting tags now and then. That is what 0.3.0 did, and the
packaging change could not be pinned until a release was cut by hand.

Cost: one more step on every change, and many more tags. The test makes the docs step mechanical.
The tag stays manual, because only someone looking at `main` can make it.
