---
id: ADR-0502
kind: decision
title: reg pre-commit runs the shipped hooks with the invoked reg, so a consumer with reg installed can gate without pinning a rev
disposition: accepted
reason: "A consumer that installs reg and gates with repo:/rev: keeps two pins of one tool in step. Plain reg commands lose the hooks' logic (render as a fixer, lint with render --check, scan never blocking), and copying the scripts drifts. Shipping them in the wheel and running them with the invoked reg keeps one copy and one CLI."
reopen_when: "A consumer needs a hook behaviour that differs between the repo:/rev: route and reg pre-commit, or the wheel's hooks diverge from the checkout's."
affects:
  - reg.py
  - pyproject.toml
  - hooks/*.sh
  - tests/test_reg_pre_commit.sh
  - tests/test_reg_wheel.sh
  - docs/reference.md
created: 2026-10-03
updated: 2026-12-07
---

**Context.** A downstream installer dropped its chesterton submodule, whose three
`pre-commit-reg-*.sh` scripts resolved the CLI beside them. Without the checkout it had only the
installed `reg`, and the wheel did not ship the scripts.

**Decision.** The wheel ships them under `reglib/_data/hooks`, resolved by `shipped.shipped_dir`.
`reg pre-commit {lint,render,scan} [FILE...]` runs `pre-commit-reg-<hook>.sh` with `REG_BIN` set
to the invoked reg (`abspath(argv[0])`, the rule `reg setup claude` uses), overriding any
`REG_BIN` in the environment, and returns the hook's exit code unchanged. A consumer writes
`repo: local`, `language: system`, `entry: reg pre-commit lint`.

Rejected:

1. **`repo:` this repository at a `rev:`** as the only route. It stays offered and is what
   `reg init --pre-commit` writes (ADR-0425), right for a repository that does not install reg;
   for one that does, it is a second pin to keep in step.
2. **`entry: reg lint` and friends.** The render fixer cannot see a rendered file it created,
   since pre-commit's modified-files check covers tracked files only, so a new record's rules
   files would land uncommitted.
3. **A Python re-implementation of the hooks.** A second copy of the scripts' logic, on top of the
   resolver duplication TODO-0354 records.

**Consequences.** A clone without `reg` on PATH fails every gated commit with "Executable `reg`
not found", loudly. The gate runs whatever reg is installed, so the consumer's installer decides
the version.
