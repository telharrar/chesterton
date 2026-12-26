---
id: ASMP-0303
kind: assumption
title: a piped reg command reports the reader going away, not its own findings
disposition: accepted
reason: main() returns EXIT_OK on BrokenPipeError, so `reg lint | head` exits 0 even when lint had findings -- the reader is gone and there is nobody left to report them to.
reopen_when: A caller pipes a reg command into a reader that closes early AND branches on the exit code -- a CI gate doing `reg lint | tee`, or any `reg ... | head` under set -o pipefail whose status is consumed.
affects:
  - reg.py
  - tests/test_reg_pipe.sh
  - hooks/pre-commit-reg-lint.sh
  - integrations/claude/reg-hook.sh
created: 2026-09-17
updated: 2026-12-26
---

**What it hides.** `reg lint` exits 1 with findings and 0 without. Piped into a reader that closes
early (`| head`, `| grep -q`, a quit pager), `main()` catches the `BrokenPipeError` and returns
`EXIT_OK`, so the pipeline reports 0 for a dirty repository. The findings were computed and
printed; nobody read them.

**Why that is right anyway.** A closed reader is a fact about the caller, not the records, and
`grep`, `git log` and `ls` answer it the same way. Before this the same pipeline exited 120, an
interpreter-shutdown flush hitting EPIPE, which was no report of findings either.

The blocking lint gate and the Claude hook both inspect the exit code and invoke reg
without a pipe. Keep that property when adding output filters. A reader that exits after
one match can hide a failure even under pipefail.

**What was done.** `main()` flushes stdout inside its `try` so a buffered EPIPE reaches the
handler, and every exception exit points fd 1 at devnull so the shutdown flush cannot raise it
again. `tests/test_reg_pipe.sh` pins it, with fixtures sized to the measured 8409-11465 byte
reproduction window.
