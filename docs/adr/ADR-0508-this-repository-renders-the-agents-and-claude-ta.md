---
id: ADR-0508
kind: decision
title: This repository renders the agents and claude targets, which reach Codex and Claude Code; Codex needs no target of its own
disposition: accepted
reason: With no target the gate's render --check checked nothing, and a clone without reg's hook got no records. agents writes one AGENTS.md index, which Codex reads; claude writes a path-scoped rules file per live record. Codex has no path-scoped rules format, and the hook's claude stand-down covers only Edit and MultiEdit, so it never silences a Codex apply_patch.
reopen_when: Codex gains a path-scoped rules format, the hook's stand-down starts covering a tool Codex edits with, or the rules one Read loads here grow past what a session can carry.
check: grep -Eq '^_HOOK_READ_FIRST_TOOLS = .*apply_patch' reg.py
affects:
  - .reg/config
  - AGENTS.md
  - .claude/rules/reg/*.md
created: 2026-10-04
updated: 2026-11-22
---

With `render_targets` unset, the gate's `reg render --check` was a no-op and the render subsystem
went undogfooded here (ADR-0274).

- **agents** writes the managed index block into `AGENTS.md`: record ids by the patterns they
  govern, plus ADR-0494's line on recording with `reg new`. Codex reads `AGENTS.md`, so this is
  Codex's target. Measured: 66 lines, 4.7 KB, loaded into every Codex session.
- **claude** writes `.claude/rules/reg/<id>.md` per live record, loaded by Claude Code when it
  reads a matching file.

**No codex target.** Codex has no rules format scoped by file pattern; `AGENTS.md` is its
instruction file. Where reg's hook is wired (ADR-0504), Codex receives each record on
`apply_patch` through `PostToolUse`.

**The stand-down does not reach Codex.** The hook stays quiet for a record whose claude rules file
is current only on `Edit` and `MultiEdit` (`_HOOK_READ_FIRST_TOOLS`, TODO-0348), because Claude
Code refuses those without a prior Read that loaded the rule. `apply_patch` has no such rule, so
Codex keeps full delivery. Once-per-session dedup is keyed on `session_id`, which Codex sends.

Rejected: **cursor and copilot**, unused here, each a file per record;
**agents only**, which leaves the per-record render and the stand-down it feeds undogfooded;
**unset**, which keeps the render check a no-op.

**Consequences.** A record edit commits the record, its rendered file and the `AGENTS.md` block;
the `reg-render` gate regenerates them (ADR-0352). Claude Code loads every matching rule with no
budget: TODO-0348 measured 23 KB on one Read of `reg.py`.
