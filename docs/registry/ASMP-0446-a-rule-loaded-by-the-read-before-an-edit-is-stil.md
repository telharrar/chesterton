---
id: ASMP-0446
kind: assumption
title: A rule loaded by the Read before an Edit is still in context when the hook stands down
disposition: accepted
reason: "Claude Code documents that path-scoped rules trigger when Claude reads a matching file and that Edit requires a prior Read in the conversation. The hook's stand-down relies on both, and on the rule surviving until the Edit: compaction or a subagent that did not do the Read could drop it, which is not documented either way."
reopen_when: An Edit is observed to proceed without the rule in context -- after /compact, in a subagent, or because Claude Code stops requiring Read before Edit -- or the docs state that rules are not re-injected after compaction.
affects:
  - reg.py
  - reglib/render.py
created: 2026-09-24
---

The hook's stand-down (TODO-0348) skips a record on an `Edit` when `.claude/rules/reg/<id>.md` is
present and byte-identical to what `render` would write now. That is only right if Claude Code
loaded the rule and still has it.

## What is documented (read 2026-09-24)

- code.claude.com/docs/en/memory: "Path-scoped rules trigger when Claude reads files matching the
  pattern, not on every tool use."
- code.claude.com/docs/en/tools-reference: Edit requires the file to have been Read in the current
  conversation.

## What is not

Whether a rule loaded on a Read survives `/compact`, and whether a subagent's Edit counts a Read
its parent made. Either could leave the record undelivered in exactly the silent way the
registry exists to prevent. `Write` and `NotebookEdit` are deliberately NOT in
`_HOOK_READ_FIRST_TOOLS`: a new file needs no Read, and the notebook rule is undocumented.

The stand-down is keyed on `claude` being in `render_targets`, so a repository that does not
render for Claude never reaches this assumption.
