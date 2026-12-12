---
id: ASMP-0521
kind: assumption
title: The tool subsystem reads shell lines with regex heuristics that err toward reporting less
disposition: accepted
reason: "tool flags and discover are advisory: a word wrongly read as a command, subcommand or flag produces a finding whose fix is wrong, while one missed only stays unchecked. So a tool counts only in command position, arguments end at the first unquoted separator outside a substitution, a subcommand is the first lower-case word of 2+ characters before any long flag, and only long flags are compared."
reopen_when: A declared tool's real invocation, subcommand or flag goes unchecked often enough to matter, or something that is not one is reported.
affects:
  - reglib/tools.py
  - tests/test_reg_tools.sh
  - tests/test_reg_tools_flags.sh
  - tests/test_reg_tools_scan.sh
symbols:
  - reglib/tools.py::extract_invocations
  - reglib/tools.py::discover
  - reglib/tools.py::_cut_at_boundary
  - reglib/tools.py::_subcommand_of
  - reglib/tools.py::capture_flags
created: 2026-11-22
---

Merged on 2026-11-22 from ASMP-0461 (command position), ASMP-0462 (where arguments end), ASMP-0463 (what a subcommand is) and ASMP-0468 (long flags only). The measured cases behind each regex layer live in the comments above `_LONG_FLAG_RE`, `_CMD_POS`, `_CMD_BOUNDARY`, `_SUBCOMMAND_WORD` and `_DISCOVER_WORD`, where someone loosening one will read them. The rejected alternative is a shell parser, whose failure is confident misreading (ASMP-0481).
