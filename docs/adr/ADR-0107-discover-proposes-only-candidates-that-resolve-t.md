---
id: ADR-0107
kind: decision
title: discover proposes only candidates that resolve to a binary
disposition: accepted
reopen_when: The default stops hiding binary-less candidates, or stops printing how many it hid, -q included.
affects:
  - reglib/tools.py
  - reg.py
  - tests/test_reg_tools.sh
  - tests/test_reg_tools_flags.sh
  - tests/_tools_lib.sh
symbols:
  - reglib/tools.py::discover
created: 2026-08-30
updated: 2026-10-05
---

`tool discover` reports every word in command position that is neither declared nor trivial.
That input is as wide as it sounds: a first-word scan of a tree of shell scripts returns `xlog`,
`if`, `local`, `the` and `e.g.` alongside `curl` and `jq`.

By default it proposes only candidates that resolve to a binary. Measured on a large shell-script
tree, that was 88 names shown against 6637 hidden. Nobody reads 6725 lines, so nobody reads any of them, and the
check then reports nothing forever while appearing to work.

The rule is also the semantically right one rather than merely the convenient one. `discover`
exists to propose tools to *declare*, and a name with no binary has no `--help` to capture and
no version to probe — so the action it proposes cannot be taken.

They are hidden, never dropped, and the count is printed so the reader knows there is a second
view. Two real classes live there: a tool the local machine does not have, and a typo of a real
one, which resolves to nothing for exactly the same reason. `--all` puts them back. A tool
installed into a virtualenv rather than on PATH, `pre-commit` often among them, is one of them.
