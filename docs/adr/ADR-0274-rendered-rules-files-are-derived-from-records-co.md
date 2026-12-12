---
id: ADR-0274
kind: decision
title: Rendered rules files are derived from records, committed, and drift-checked by the gate
disposition: accepted
reason: Automatic retrieval was Claude-only, while every harness now has a native path-scoped rules file. reg render compiles the live records into those files, so every harness gets the same delivery. The output is committed because it must reach clones and harnesses that never run reg; the gate's render --check keeps it honest, rendering being deterministic enough that staleness is a fact.
reopen_when: "A harness gains a real pull-side retrieval path (an MCP server the agent is obliged to consult, or a rules format that can load on demand), which would make committing derived files unnecessary. Or a target's pattern budget starts binding: `render --check` naming a rule past Claude Code's per-rule cap of 1,000 brace-expanded patterns."
affects:
  - reglib/render.py
  - hooks/pre-commit-reg-lint.sh
created: 2026-09-12
updated: 2026-11-22
---

`reg render` compiles every **live** record (disposition not in `hook_hide_dispositions`) into
one rules file per record per configured target: `.claude/rules/reg/<id>.md` with `paths:`,
`.cursor/rules/reg-<id>.mdc` with `globs:`, `.github/instructions/reg-<id>.instructions.md` with
`applyTo:`. The piece is the hook's compact one; the patterns are `affects` plus the path half of
`symbols`.

`reg render --check`, run by `hooks/pre-commit-reg-lint.sh` after `lint`, names every stale,
missing or orphaned file and exits 1. Generated files carry a marker comment and
`reglib/render.py` deletes only those, so a hand-written rule beside them is never collateral.

`render_targets` is empty by default (`--check` then no-ops); `copilot` and `cursor` gave 612
files for 306 live anchored records. `claude` can join: the hook stands
down on an Edit for a record whose rules file is current (TODO-0348), so a clone
without reg still gets the records, at the price of rules files having no budget.

Cost: editing a record is two files in the commit. Claude Code caps each rule's `paths:` at 1,000
brace-expanded patterns. The cap is per rule, not shared; `render` names any rule whose anchors overrun it, since Claude Code would quietly stop matching.

Rejected: an MCP server (pull-based: the agent must remember to ask, the one thing reg exists to
remove); gitignoring the output (a fresh clone or a harness without reg sees nothing); rendering
full bodies (a rules file is the compact form; standing context spent on the argument is how a
rules directory stops being read).
