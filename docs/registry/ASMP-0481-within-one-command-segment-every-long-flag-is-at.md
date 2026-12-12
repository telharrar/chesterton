---
id: ASMP-0481
kind: assumption
title: Within one command segment, every long flag is attributed to the leftmost command in it
disposition: accepted
reason: The alternative is parsing shell, whose failure mode is confident misreading rather than over-eager reporting; tool flags is advisory so this class is affordable
reopen_when: tool flags stops filing an inner command's long flags against the outer command of a pass-through construct (sh -c, xargs, env, sudo, timeout, find -exec), or --strict is wired into a blocking hook.
check: grep -n "strict" hooks/pre-commit-reg-scan.sh
affects:
  - reglib/tools.py
  - tests/test_reg_tools.sh
  - tests/test_reg_tools_flags.sh
symbols:
  - reglib/tools.py::extract_invocations
created: 2026-09-27
updated: 2026-11-22
---

Replaces ASMP-0120 ("every long flag on a line is attributed to the leftmost command on it"), whose title went stale when ASMP-0462 cut an invocation's tail at the first unquoted shell separator. A second command joined by `|`, `&&`, `;` or a redirect no longer lends its flags to the first; what still holds is attribution within one segment. See ADR-0522 for why this is a new record rather than a retitle.

`extract_invocations` credits every long flag after a tool name, up to the end of its segment, to that tool. That is wrong whenever a segment runs one command through another, since no separator stands between the outer command and the inner one: `sh -c "..." "" --unattended`, `xargs chown`, `env A=B`, `sudo -u x`, `timeout 5`, `find -exec`. For the prefixes `_CMD_POS` skips (ASMP-0521: `xargs`, `env`, `exec`, `nohup`, `time`, `command`, a bare `sudo`) the inner command is credited as well; for `sudo -u root`, `timeout 5`, `sh -c` and `find -exec` it is not. In all six the inner command's flags are also filed against the outer tool, which is the half `reopen_when` names.

Fixing it properly means parsing shell, a different program with worse failure modes: a parser that gets a heredoc or a `$(...)` wrong reports confidently about a line it misread, where this reports over-eagerly about a line it read correctly. The worked example (the oh-my-zsh install one-liner, `--unattended` filed against curl) is in ASMP-0120's body.
