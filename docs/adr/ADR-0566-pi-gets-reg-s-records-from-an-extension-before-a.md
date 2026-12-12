---
id: ADR-0566
kind: decision
title: "pi gets reg's records from an extension: before_agent_start for the prompt's files, tool_result for the file an edit or write changed"
disposition: accepted
reason: pi has no shell hooks; its extensions are TypeScript modules it loads from ~/.pi/agent/extensions. before_agent_start can add a message to a run a prompt started, and tool_result can append to a tool's result before the model reads it, so the records reach the model at the same two moments as Claude Code's hook.
reopen_when: pi renames before_agent_start or tool_result, its edit and write tools stop taking a path, or Node stops running the file by stripping its types.
affects:
  - integrations/pi/**
  - reglib/setup.py
  - reglib/doctor.py
  - tests/test_reg_pi.sh
  - tests/_fake_openai.py
  - reg.py
symbols:
  - reg.py::cmd_setup_pi
created: 2026-12-11
updated: 2026-12-11
---

**Decision.** reg ships integrations/pi/chesterton/index.ts. before_agent_start, for a run a user prompt started, runs `reg hook` on a UserPromptSubmit payload from the session's cwd and returns its text as a message (customType chesterton, display false: the model reads it, the terminal does not show it). tool_result, for edit and write that did not fail, runs it on a PostToolUse payload for the file, read against the session's cwd, and appends the text to the result's content, keeping structuredContent. The session id is pi's, so the per-session dedup holds.

**Which reg.** As the Hermes plugin (ADR-0565): REG_BIN, else the reg of the install the extension's real path sits in, else `reg` on PATH, and a once-per-session notice when none runs. `reg setup pi` links $PI_CODING_AGENT_DIR/extensions/chesterton (default ~/.pi/agent). pi loads every extension there, so the link is the whole wiring; `reg doctor` (pi-extension) checks that it resolves.

**Tested** without a pi account: the file imports only pi's types, so Node runs its handlers by stripping them. Where a pi is at hand, tests/test_reg_pi.sh runs it against tests/_fake_openai.py, which now streams. On pi 1.10.0 (2026-12-11) the first request carried the prompt's record and the second the write's.
