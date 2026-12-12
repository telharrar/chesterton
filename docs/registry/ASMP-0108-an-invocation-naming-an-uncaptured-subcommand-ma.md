---
id: ASMP-0108
kind: assumption
title: An invocation naming an uncaptured subcommand makes no claim at all
disposition: accepted
reason: Widening to the root help reported real flags as invented -- measured at 150 of 150 findings, nearly all git config --global
reopen_when: capture_flags stops returning None for an uncaptured subcommand of a tool that does not declare `*` in its subcommands column.
check: test "$(sed -n '/^def capture_flags/,/^def [a-z_]*(/p' reglib/tools.py | grep -c 'return None')" -lt 3
affects:
  - reglib/tools.py
  - reg.py
  - tests/test_reg_tools.sh
  - tests/test_reg_tools_flags.sh
symbols:
  - reglib/tools.py::capture_flags
pattern: P-0003
pattern_gloss: unknown coerced into a positive finding
created: 2026-08-30
updated: 2026-11-22
---

`capture_flags` has three branches and the third is the doctrine: a line naming a subcommand whose
help was never captured gets `None` -- "we have no basis" -- not a fall back to the root help.

Widening used to apply there. `git config --global` was checked against `git --help`, a list of
git's *commands*, so `--global` was reported as unknown: 150 of the 150 findings on the repo
measured, a false-positive rate of one in a check whose value is not crying wolf. That is unknown
coerced into an answer (P-0003).

`None` and `set()` differ and the caller must keep them apart. `None` is "we did not look at the
right file"; an empty set is "we looked, and the capture names no long flag". Both mean no
finding, but only `None` is a gap the caller must report.

**The assumption:** a subcommand's flags are not reliably derivable from the root help. It holds
for git-shaped tools and fails for systemctl-shaped ones, where the cost is a false *gap*, the
safe direction.

A tool may declare `*` in its subcommands column, for tools like systemctl whose `<sub> --help`
prints the root help byte for byte; `capture_flags` then reads `root.txt` for every uncaptured
subcommand. That is a declaration, not unasked widening: every undeclared tool still gets `None`,
and the check's count of `return None` branches is unchanged.
