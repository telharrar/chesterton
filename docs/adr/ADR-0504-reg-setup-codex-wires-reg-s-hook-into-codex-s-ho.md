---
id: ADR-0504
kind: decision
title: reg setup codex wires reg's hook into Codex's hooks.json, and reg hook reads the files an apply_patch names
disposition: accepted
reason: Codex's hooks take Claude's events, payload fields and additionalContext, so the same script and CLI serve both. Codex edits through apply_patch, whose payload names its files only in the patch, so reg hook reads them there. Setup merges into hooks.json, which other tools also write, by reg setup claude's ownership rules.
reopen_when: Codex changes apply_patch's payload or the hooks.json schema, or edits files through a tool other than apply_patch, so an edit Codex makes delivers no record.
affects:
  - reg.py
  - reglib/setup.py
  - integrations/claude/reg-hook.sh
  - tests/test_reg_setup.sh
  - tests/test_reg_wheel.sh
  - docs/reference.md
created: 2026-10-03
updated: 2026-12-12
---

**Measured on Codex CLI 0.159.2:** `PostToolUse` (for `apply_patch`) and `UserPromptSubmit` carry
Claude's field names, and `hookSpecificOutput.additionalContext` reaches the
model on both. But `apply_patch`'s `tool_input` is `{"command": "<patch>"}`, naming paths only on
its `*** Update File:`, `*** Add File:`, `*** Delete File:` and `*** Move to:` lines.

- **The hook.** `reg hook` reads those four header lines, for `tool_name` `apply_patch` only; a `Bash` command quoting one is not a patch.
- **The setup.** `reg setup codex` links the same `reg-hook.sh` under `$CODEX_HOME` (default
  `~/.codex`, or `--config-dir`) and merges into `hooks.json` a `PostToolUse` entry matching
  `^apply_patch$` and a `UserPromptSubmit` entry, each running `env REG_BIN='<this reg>' bash
  '<cfg>/reg-hook.sh'` with a 30 s timeout, with `reg setup claude`'s refusal rules (ADR-0491).
- **Skills.** None linked: Codex reads `~/.agents/skills`, which `reg setup skills` covers
  (ADR-0501).
- **Trust.** Codex runs a non-managed hook only once approved in `/hooks` against a hash of its
  entry, and silently skips an untrusted one non-interactively. So a run that writes entries says
  so; a changed `REG_BIN` must be trusted again. `reg doctor` checks approval (ADR-0505).

**Verified on 0.160.0:** a `codex exec` whose prompt named no file edited the governed file via
`apply_patch`, and the record arrived after the edit. With global and project `.codex` both wired,
the second entry delivered nothing (116 bytes against 457): dedup holds across entries.

Rejected: a separate `integrations/codex/` script (an identical copy); linking skills
(where Codex reads them is the deployer's knowledge).
