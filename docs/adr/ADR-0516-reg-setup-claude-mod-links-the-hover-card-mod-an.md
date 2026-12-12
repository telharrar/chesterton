---
id: ADR-0516
kind: decision
title: reg setup claude --mod links the hover-card mod and lists it in CLAUDE_CODE_PLUGIN_DIRS; opt-in once, kept by every later run
disposition: accepted
reason: Claude Code reads a persistent plugin folder only from settings.json's env.CLAUDE_CODE_PLUGIN_DIRS. The mod is opt-in because it is early-access UI loaded into every session; once set up, a run without --mod keeps it, since the run that follows each upgrade knows nothing of the flag and must re-point the link into the new install.
reopen_when: Claude Code gains a user mods directory it scans by itself, or a wheel install stops being a folder Claude Code may write its generated types into.
affects:
  - reglib/setup.py
  - integrations/claude/reg-hover/**
  - tests/test_reg_setup.sh
symbols:
  - reglib/setup.py::plan_claude
  - reglib/setup.py::mod_is_set_up
  - reglib/setup.py::_plan_settings
  - reglib/setup.py::_listed_plugin_dirs
created: 2026-10-17
updated: 2026-11-22
---

Linked, not copied, like the hook and the skills (ADR-0491): the link follows an upgrade. Claude Code writes its API types and a tsconfig.json into every mod folder it loads, so a session writes into the shipped directory: the installed package's _data, or a checkout, where integrations/claude/reg-hover/.gitignore keeps them out of git. The settings value outranks an exported CLAUDE_CODE_PLUGIN_DIRS, so every folder already listed stays, in its place; a value that is not a string, an empty list included, is refused even with --force. The mod is set up while both halves are: reg's link and the entry naming it. Removing either by hand turns it off and no later run brings it back; a run drops an entry whose link is gone, so Claude Code is not left a folder that is not there. tests/test_reg_setup.sh pins the opt-in, the re-point, the kept entries and the refusals.
