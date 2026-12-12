---
id: ADR-0565
kind: decision
title: "Hermes gets reg's records from a plugin: pre_llm_call for the prompt's files, transform_tool_result for each file an edit changed"
disposition: accepted
reason: Hermes's shell hooks add text only through pre_llm_call, once per turn before the loop, so they cannot answer an edit. An in-process plugin's transform_tool_result gets write_file's and patch's JSON result, which names the changed files by absolute path, so the records ride on the result the model reads next, beside every field Hermes wrote.
reopen_when: Hermes lets a shell hook add context after a tool call, or write_file or patch stop naming files_modified in their result, or Hermes renames the two hooks.
affects:
  - integrations/hermes/**
  - reglib/setup.py
  - reglib/doctor.py
  - tests/test_reg_hermes.sh
  - reg.py
symbols:
  - reg.py::cmd_setup_hermes
created: 2026-12-11
updated: 2026-12-11
---

**Decision.** reg ships a Hermes plugin, integrations/hermes/chesterton. pre_llm_call runs `reg hook` on a UserPromptSubmit payload from the session's directory (Hermes's recorded task cwd, else TERMINAL_CWD) and returns its text as context. transform_tool_result, for write_file and patch only, runs `reg hook` on a PostToolUse payload per changed file, from that file's folder, and adds the text to the JSON result as registry_records. Anything that fails leaves the result untouched.

**Which reg.** REG_BIN, else the reg of the install the plugin's real path sits in (a checkout's reg.py, or the bin/reg of a wheel's environment), else `reg` on PATH. `reg setup hermes` links the plugin from the reg that runs it, so the link carries the reg. When none runs, the agent is told once per session.

**Enabling stays Hermes's.** `reg setup hermes` only links $HERMES_HOME/plugins/chesterton. Hermes loads a plugin once plugins.enabled names it, and `hermes plugins enable chesterton` is that consent step. `reg doctor` (hermes-plugin) says whether the link resolves and whether config.yaml enables it, read line by line since reg has no YAML library.

**Checked** 2026-12-11 through Hermes's own plugin manager (discover_plugins, invoke_hook) on Hermes v1.0.0+1546, in a scratch home: both hooks delivered. Not run against a model: every session runs in one gateway, which loads plugins at its start.
