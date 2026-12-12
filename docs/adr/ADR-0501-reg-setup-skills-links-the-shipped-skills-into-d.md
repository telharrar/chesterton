---
id: ADR-0501
kind: decision
title: reg setup skills links the shipped skills into directories the caller names, rather than knowing each agent
disposition: accepted
reason: reg setup claude covers one agent, so a consumer deploying the skills to OpenCode, Codex or minimax still needed a checkout to link from. Which directory each agent reads is the deployer's knowledge, and one depends on an environment variable, so reg takes the directories and applies ADR-0491's rules to each.
reopen_when: An agent needs more than a skills directory (a hook, a settings entry) for reg to be useful in it, or a consumer has to wrap reg setup skills to find its directories.
affects:
  - reglib/setup.py
  - reg.py
  - tests/test_reg_setup.sh
  - tests/test_reg_wheel.sh
created: 2026-10-03
updated: 2026-12-07
---

`reg setup claude` (ADR-0491) links the hook and both skills for Claude Code. A machine-setup
installer also deploys the two skills to OpenCode (`~/.config/opencode/skills`), Codex (`~/.agents/skills`)
and minimax (`${MINIMAX_DATA_DIR:-~/.minimax}/skills`), and could only do it by linking into a
checkout of this repository.

`reg setup skills DIR...` links `decision-registry` and `reg-curate-docs` into each DIR, with the
same rules and code as `reg setup claude`: everything is planned before anything is written,
across every DIR; a link whose target ends in the shipped path is reg's and is re-pointed;
anything else is a conflict that blocks the whole run unless `--force`, which moves it aside. A
DIR that exists and is not a directory is refused even with `--force`. A missing DIR is created.
No hook, no settings.

Rejected: one target per agent (`reg setup opencode`, `reg setup codex`). reg would hardcode where
each agent looks, and those paths are not stable: minimax's moves with an environment variable,
Codex's has moved before. A named target is still right when an agent needs more than skills:
Claude has its hook and settings, and Codex's hook gets `reg setup codex` (ADR-0504), while its
skills still go to `~/.agents/skills` through this command.

Cost: `reg doctor`'s `claude-links` check looks only under Claude's config directory, so a link
made elsewhere can dangle unseen after reg is uninstalled or its uv tool is rebuilt on another
Python. The remedy is to re-run the command after every install.
