---
id: ADR-0537
kind: decision
title: A bench harness's isolated home holds only the agent's login, and hook wiring lives only in a hooked cell's own home
disposition: accepted
reason: An agent reads its user's hooks, skills, rules and plugins from its home, and any of them reaching bare makes the control the treatment (ADR-0277). Claude's config dir holds no hooks, so one per sweep is safe; agy's hooks must live in its home, so agy gets a home per cell, built fresh and removed after, and bare's holds the login alone.
reopen_when: A bare cell's home or config dir holds anything but the login; a home outlives its cell; or a harness is added whose isolation shares one home across conditions while hooks live in it; or a file a cell writes into the shared Claude config dir is read by a later cell.
affects:
  - reglib/harness/agy.py
  - reglib/harness/claude.py
  - reglib/harness/base.py
created: 2026-11-23
updated: 2026-12-07
---

2026-11-30: one Claude config dir per sweep is safe for hooks, not for what cells write into it. Cells are worktrees of one repository, and Claude Code files auto-memory under the repository's own path, so the second smoke run made projects/-home-...-<repository>/memory/, which every later cell, bare included, would read. It was empty. Since 0.19.11 every Claude cell runs with CLAUDE_CODE_DISABLE_AUTO_MEMORY=1.
