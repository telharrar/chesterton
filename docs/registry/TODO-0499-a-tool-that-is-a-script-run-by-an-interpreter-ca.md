---
id: TODO-0499
kind: deferred
title: A tool that is a script run by an interpreter cannot be declared, probed or captured
disposition: wontfix
reason: One case in two months, and covering it takes three pieces of work (a locator for interpreter plus script, probe and capture through the interpreter, and invocation extraction that reads the interpreter's argument) for a capture that today only reg tool show would read.
reopen_when: A consumer needs the flag check or the hook to cover a script run as 'python <path>/script.py', or a second interpreter-run tool is declared.
affects:
  - reglib/tools.py
created: 2026-10-03
updated: 2026-12-12
---

Found on 2026-10-03 in another project. Its script `infer.py` is mode 644 with no shebang and runs as `python <checkout>/app/infer.py` inside its own environment, so no location makes it resolve: `shutil.which` wants an executable. A locator for interpreter plus script was deferred from ADR-0496.

Deferred because a capture would reach almost nothing. The flag check and the hook find a tool only where its declared name is in command position (`_CMD_POS` in reglib/tools.py), and measured on 2026-10-03, `python tools/infer/app/infer.py --seq_data x` yields no invocation at all; the bare `infer.py --seq_data x` yields `--seq`, because `_LONG_FLAG_RE` stops at the underscore. Only `reg tool show` would read the capture.

Doing it properly is three pieces, not one: a locator naming interpreter and script; probe and capture running `[interpreter, script, ...]`; and invocation extraction learning `<interpreter> <path>/<name>` as a call of `<name>`.
