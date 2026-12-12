---
id: ADR-0277
kind: decision
title: The benchmark child runs in a pristine CLAUDE_CONFIG_DIR, never the user's
disposition: accepted
reason: Inherited, a ~/.claude where reg is set up wires reg hook into every session and installs a decision-registry skill, so the bare condition received the governing record on its first edit exactly as hook did. The control would have matched the treatment. bench.py rebuilds <out>/claude-config/ from the login alone and adds --setting-sources project,local and --strict-mcp-config.
reopen_when: A smoke run's bare transcript shows a hook additionalContext or a decision-registry skill (PREREGISTRATION.md stop condition 5); or Claude Code stops reading .claude.json and .credentials.json from CLAUDE_CONFIG_DIR; or a smoke run's init event lists a plugin or mod from the user's own setup.
affects:
  - reglib/bench.py
  - bench/PREREGISTRATION.md
  - reglib/harness/claude.py
created: 2026-09-14
updated: 2026-12-12
---

The pristine directory holds .credentials.json and a .claude.json reduced to the account keys plus hasCompletedOnboarding. Not copied: settings.json, skills/, plugins/, hooks/, commands/. REG_HOOK_DISABLE was rejected as the fix: reg.py honours it too, so it would silence the benchmark's own hook condition along with the user's.

2026-11-23: pristine_config moved to reglib/harness/claude.py with the Claude adapter (ADR-0533); unchanged.

2026-11-30: the config dir was not the only way in. A sweep launched from inside a Claude Code session passed that session's variables to every cell: CLAUDE_CODE_PLUGIN_DIRS loaded the launching session's plugins into bare as well, and CLAUDE_EFFORT set an effort the registration leaves to the harness default. That smoke run was discarded. Since 0.19.10 cell_env passes nothing named CLAUDE* except the CLAUDE_CONFIG_DIR it sets.
