---
id: ADR-0523
kind: decision
title: The Claude Code plugin's hook runs the reg.py inside the plugin's own copy, never an installed reg
disposition: accepted
reason: Claude Code copies the whole repository into its plugin cache, so the plugin holds a complete reg. Running that copy makes two commands the whole install and pins the hook to the plugin's version, as the pre-commit hooks prefer the reg beside them. Running an installed reg instead would do nothing until reg was installed, and a hook does not inherit a login shell's PATH.
reopen_when: Claude Code stops copying files outside the declared components into the plugin cache, or plugin users report the hook and their terminal reg disagreeing about the records because the two are at different releases.
check: bash tests/check-suite.sh tests/test_reg_plugin.sh
affects:
  - .claude-plugin/*.json
  - integrations/claude/hooks.json
  - reglib/doctor.py
  - tests/test_reg_plugin.sh
created: 2026-11-22
updated: 2026-12-26
---

The repository is its own marketplace: .claude-plugin/marketplace.json lists one plugin, chesterton, whose source is the root. plugin.json points its hooks at integrations/claude/hooks.json, because the root hooks directory holds the pre-commit scripts. Both events and the matcher are the ones reg setup claude wires, and each runs the shipped reg-hook.sh with REG_BIN set to the reg.py under CLAUDE_PLUGIN_ROOT.

**Versioning.** plugin.json's version is __version__, held there by the version-refs suite. Claude Code keeps the cached copy until that string changes, which fits one release per change (ADR-0489).

**Rejected.** An installed reg found on PATH: no second copy, but the plugin is inert until reg is installed, which defeats the point. A bundled reg as a fallback after PATH: a hook with two sources of truth, where which one ran is invisible.

**The cost.** A plugin user with reg also installed has two copies that can be at different releases. The record format is versioned separately and changes only on a breaking release, so a mismatch shows as a schema refusal rather than wrong records. Plugin and reg setup claude together deliver each record twice; reg doctor warns, reading enabledPlugins in the user and project settings. The hover-card mod stays with reg setup claude --mod, since Claude Code loads it through CLAUDE_CODE_PLUGIN_DIRS, not as a marketplace plugin.
