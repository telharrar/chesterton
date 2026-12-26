---
id: TODO-0326
kind: deferred
title: A git mv breaks every anchor into the renamed file, and nothing repairs them
disposition: done
reason: "Closed 2026-09-24 by reg reanchor: it rewrites broken affects and symbols entries a rename gives exactly one resolving answer for, carries check commands along, and lists everything else. Lint names it when its dangling-anchor errors follow a rename git sees, so it fires without being remembered."
reopen_when: A rename in this repo has its anchors repaired by hand because reanchor could not, or test_reg_reanchor.sh stops passing.
check: bash tests/check-suite.sh tests/test_reg_reanchor.sh
affects:
  - reglib/reanchor.py
  - reg.py
  - tests/test_reg_reanchor.sh
created: 2026-09-18
updated: 2026-12-26
---

Closed by `reg reanchor`. The command does the writing: it reads `git diff -M` against HEAD (or
`--ref`), or takes `OLD NEW` for a rename git cannot pair because the new side is untracked. Lint
does the remembering: with `dangling-glob` or `bad-symbol` errors it asks git once and prints
`run: reg reanchor (N rewrite(s) follow a rename git sees)`. Lint itself stays git-free and still
blocks; the hint is computed in `cmd_lint`, only on a run that already has such an error.

What is rewritten, and why each limit is there:

- **Only broken anchors.** A glob that still matches is the author's claim about scope; a rename is
  not evidence it changed. `build_*.sh` keeps governing a renamed `build_x.sh`.
- **Only a single resolving answer.** Directory renames come from stripping common trailing
  components. A glob follows only through its literal head: `src/old/**` becomes `src/new/**`, but
  `src/o*/x.py` is left for a human. A directory split across two destinations is reported.
- **`check` follows, prose does not.** A check naming a missing path breaks silently
  (`! bash tests/gone.sh` exits 0, read as REOPEN). A title or body naming the old path may be
  history, so it is listed.
- **Lost coverage is listed.** A live glob that matched the old path and not the new fails
  nothing, which is the reason to say so.

Edits are line-level, and every edited header is parsed back and compared before any file is
written.
