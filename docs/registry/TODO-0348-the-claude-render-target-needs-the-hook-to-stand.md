---
id: TODO-0348
kind: deferred
title: The claude render target needs the hook to stand down per record
disposition: done
reason: "Closed 2026-09-24: on an Edit, which Claude Code refuses without a prior Read, the hook stands down for every record whose .claude/rules file is present and current, and names those ids in one line. Write, prompts and stale files get full delivery. Enabling claude is now a cost question each repository answers: rules files have no budget."
reopen_when: The hook details a record on an Edit whose current rules file was loaded by the Read, or stands down for one it cannot show was loaded (ASMP-0446 carries the second).
check: bash tests/check-suite.sh tests/test_reg_render.sh
affects:
  - tests/test_reg_render.sh
  - reglib/render.py
  - reg.py
  - .reg/config
created: 2026-09-19
updated: 2026-12-26
---

A bare `git clone` of this repository opened in Claude Code **with reg not installed** gets no
records: the hook delivers them here, and it is not there. The `claude` render target fills that
hole, but the two deliveries sit at different scopes -- whether the hook is installed is a property
of the machine, while `.claude/rules/reg/*.md` is committed and reaches every clone -- so one tree
carries both. Gitignoring the output is rejected in ADR-0274: a fresh clone then sees nothing.

The hook therefore stands down for a record whose `.claude/rules/reg/<id>.md` is present and
current, because Claude Code has loaded it already. Three edges, checked against the documentation
(code.claude.com/docs/en/memory):

1. **Triggers.** Rules load when Claude READS a matching file, so the stand-down is limited to
   `Edit` and `MultiEdit`, which Claude Code refuses without that Read. `Write` (a new file needs no
   Read), `NotebookEdit` (undocumented) and `UserPromptSubmit` (a prompt reads nothing) keep full
   delivery. The remaining gap, compaction and subagents, is ASMP-0446.
2. **Budget.** A record that stands down loses the hook's arbitration -- `hook_budget`,
   `hook_min_per_file`, `hook_max_paths`, rotation -- and is delivered flat: 23 KB of rules on one
   Read of reg.py. That is the cost a repository weighs before enabling the target.
3. **The 1,000-pattern limit** is per rule and counts only brace-expanded patterns, not one budget
   across all rules. No anchor here uses braces, so it does not apply; `render` warns per rule.
