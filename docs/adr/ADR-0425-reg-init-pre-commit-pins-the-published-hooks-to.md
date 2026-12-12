---
id: ADR-0425
kind: decision
title: reg init --pre-commit pins the published hooks to the running release, never a local path
disposition: accepted
reason: "The generated file is committed, so it must work in every clone and in CI; repo: local with an absolute path to this installation's hook scripts worked only on the machine that ran reg init. The running release's own tag is the one rev reg can vouch for without a placeholder."
reopen_when: __version__ is bumped without its v<version> tag being pushed, so the generated rev names nothing; or _UPSTREAM_REPO stops naming this repository's remote.
affects:
  - reg.py
  - tests/test_reg_records.sh
  - .pre-commit-hooks.yaml
created: 2026-09-23
updated: 2026-11-22
---

`reg init --pre-commit` generates a remote `repo:` for this repository, pinned to
`rev: v<__version__>`, listing `reg-render`, `reg-lint`, `reg-scan` in that order, with
`default_install_hook_types: [pre-commit, pre-merge-commit, pre-push]`. `__version__` is bumped
only when its tag is cut, so that rev exists and ships the hooks it names.

It replaced a `repo: local` config naming this installation's hook scripts by absolute path,
which broke the committed gate in every other clone and CI. That config also omitted
`reg-render`, so a repository that later set `render_targets` had no fixer ahead of lint's
`render --check`, and set no install hook types, so a bare `pre-commit install` left
`pre-merge-commit` and `pre-push` uninstalled.

`tests/test_reg_records.sh` pins the portability (no local path), the rev
against `reg --version`, the hook order, the install stages, and that every id it names exists
in `.pre-commit-hooks.yaml`.

Rejected:

- **`repo: local` with `entry: reg lint`**, relying on `reg` on `PATH`. It bypasses the hook
  scripts that make the gate a no-op in a repository that never ran `reg init` and refuse to skip
  when no CLI answers, and it pins nothing: each clone runs whatever `reg` it has.
- **The checkout's commit sha.** It may be unpushed, and an installed copy is not a checkout.

The cost: reg run from an unreleased checkout pins the *previous* release, so adopters get later
fixes only at the next tag. A pin to code nobody can fetch is worse than one to slightly older code.
