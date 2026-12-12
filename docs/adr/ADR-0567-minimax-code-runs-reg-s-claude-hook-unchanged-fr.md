---
id: ADR-0567
kind: decision
title: MiniMax Code runs reg's Claude hook unchanged from its hooks.json, and setup switches the file on only where nothing else would start
disposition: accepted
reason: "MiniMax Code reads a settings-shaped hooks.json from its data dir, sends Claude's payload fields, runs a hook from the session's directory and passes a PostToolUse or UserPromptSubmit additionalContext to the model, so reg-hook.sh works as it is. Its user hooks run only under a top-level \"enabled\": true, and turning that on wakes every hook in the file."
reopen_when: A live MiniMax Code session shows a PostToolUse or UserPromptSubmit additionalContext not reaching the model, or MiniMax renames its write and edit tools, or drops the top-level switch.
affects:
  - reglib/setup.py
  - reglib/doctor.py
  - tests/test_reg_minimax.sh
  - reg.py
symbols:
  - reg.py::cmd_setup_minimax
created: 2026-12-11
updated: 2026-12-11
---

**Decision.** `reg setup minimax` links reg-hook.sh under $MINIMAX_DATA_DIR (default ~/.minimax) and merges PostToolUse (matcher edit|write) and UserPromptSubmit entries into its hooks.json, by `reg setup codex`'s rules. MiniMax's write names its file in tool_input.path and edit in file_path; `reg hook` reads both.

**The switch.** Absent means off. reg writes "enabled": true only when the file holds no hook but reg's, so nothing that never ran starts running. An explicit false stays. Otherwise setup says what to set, and `reg doctor` (minimax-hook) warns while the file is not on.

**Evidence.** Read from MiniMax Code 0.8.8's bundle (2026-12-11): the hooks.json loader and its enabled field, the payload builder (hook_event_name, session_id, cwd, tool_name, tool_input), the spawn's cwd (the session's), and the output parser keeping additionalContext for PostToolUse and UserPromptSubmit. Not run live: the scratch install lacked its native SQLite module, whose build needs install scripts. tests/test_reg_minimax.sh runs it against the scripted model when MCODE_BIN names a working mcode.
