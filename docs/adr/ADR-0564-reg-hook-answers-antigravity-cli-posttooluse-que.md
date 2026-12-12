---
id: ADR-0564
kind: decision
title: "reg hook answers Antigravity CLI: PostToolUse queues the edited file, PreInvocation delivers its records"
disposition: accepted
reason: "agy's PostToolUse can add no context: it answers {} or overwriteResult, which replaces a result it never sees. Only PreInvocation injects text, before every model call, so the edit is queued and delivered on the next call, the one Claude Code's PostToolUse context reaches too. agy runs a hook in the directory holding hooks.json, so the repository comes from the payload's cwd."
reopen_when: An agy release lets a hooks.json PostToolUse add context to the model, or runs hooks in the workspace, or a live agy session shows a queued edit's records arriving later than the next model call.
affects:
  - reglib/hook_agy.py
  - reglib/setup.py
  - reglib/doctor.py
  - integrations/claude/reg-hook.sh
  - tests/test_reg_agy.sh
  - reg.py
symbols:
  - reg.py::_hook_agy
  - reg.py::cmd_setup_agy
created: 2026-12-11
updated: 2026-12-11
---

**Context.** The bench drove agy through a relay (reglib/harness/agy_relay.py): PostToolUse queued each edited path beside a cell's logs, and PreInvocation delivered the queue. A person's sessions needed the same.

**Decision.** `reg hook` reads agy's camelCase payloads (reglib/hook_agy.py). PostToolUse on a tool named edit, write, create or replace queues the file per conversation under the hook's state directory and answers {}. PreInvocation delivers what the prompt's files carry at a turn's start (invocationNum 0), and what each queued file carries on every call, as one systemMessage step, through the same core and dedup as Claude's payloads. agy parses hook output strictly, so every call gets exactly one JSON object. `reg setup agy` links reg-hook.sh under ~/.gemini/config and adds a hook named reg to its hooks.json. `reg doctor` checks it (agy-hook).

**The root.** Without --root, `reg hook` no longer returns early when the cwd is in no repository. For agy it finds the repository from the payload's cwd. A Claude or Codex payload with no root still gets nothing.

**Checked live** on agy 1.5.28 (2026-12-11): a prompt naming a governed file got its record before the first model call, and an edit to an unnamed file got it on the call right after the edit.

**Not chosen.** overwriteResult: the hook never sees the original result, so appending records would erase it. An agy plugin with additional_context: its hook runs from the plugin folder with no REG_BIN, the problem ADR-0523 solved for Claude. It can come later.
