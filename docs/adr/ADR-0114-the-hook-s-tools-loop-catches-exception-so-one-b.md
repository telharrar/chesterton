---
id: ADR-0114
kind: decision
title: The hook's tools loop catches Exception so one bad path costs one file
disposition: accepted
reopen_when: The except narrows again.
check: out=$(bash tests/test_reg_tools_scan.sh 2>&1); rc=$?; ! { test "$rc" -eq 0 && grep -q 'does not swallow' <<<"$out"; }
affects:
  - reg.py
  - tests/test_reg_tools.sh
  - tests/test_reg_tools_scan.sh
symbols:
  - reg.py::cmd_hook
created: 2026-08-30
updated: 2026-10-05
---

Every other file read in this CLI catches `(OSError, UnicodeDecodeError)`, which is the right
pair: a file that is missing and a file whose *bytes* are not UTF-8. The read inside the hook's
tools loop catches `Exception`, and the difference is not carelessness.

Two ways a **path** is unopenable are outside that pair. An embedded NUL raises `ValueError`
from `open()`; a lone surrogate raises `UnicodeEncodeError` while encoding the filename. Both
reached `cmd_hook`'s outer `except Exception`, which returns `EXIT_OK` having printed nothing —
by design, because a registry that breaks an edit because its own hook threw is worse than one
that says nothing.

What that discarded was not the tools block. A PostToolUse payload reads `file_path`, `path` and
`notebook_path`, so one malformed name alongside one perfectly good one threw away every
**record** block already built for the good path — the half that outranks tools, silently, on
the one file whose name happens to be odd.

Catching broadly here means one bad path costs one file. It is the narrower behaviour, not the
wider one, despite the wider `except`.

`tests/test_reg_tools_scan.sh` drives both shapes through the real hook, with a control assertion
that `_hook_paths` really keeps the malformed name — without it the test would pass on a payload
of one ordinary path and prove nothing.
