---
id: ASMP-0303
kind: assumption
title: a piped reg command reports the reader going away, not its own findings
disposition: accepted
reason: "main() returns EXIT_OK on BrokenPipeError, so `reg lint | head` exits 0 even when lint had findings -- the reader is gone and there is nobody left to report them to. Checked 2026-09-17: no consumer pipes reg into a reader that closes early AND branches on the status. The body names the one pipe that does exist and why it is not one."
reopen_when: A caller pipes a reg command into a reader that closes early AND branches on the exit code -- a CI gate doing `reg lint | tee`, or any `reg ... | head` under set -o pipefail whose status is consumed.
affects:
  - reg.py
  - tests/test_reg_pipe.sh
  - hooks/pre-commit-reg-lint.sh
  - integrations/claude/reg-hook.sh
  - skills/reg-curate-docs/SKILL.md
created: 2026-09-17
updated: 2026-11-22
---

**What it hides.** `reg lint` exits 1 with findings and 0 without. Piped into a reader that closes
early (`| head`, `| grep -q`, a quit pager), `main()` catches the `BrokenPipeError` and returns
`EXIT_OK`, so the pipeline reports 0 for a dirty repository. The findings were computed and
printed; nobody read them.

**Why that is right anyway.** A closed reader is a fact about the caller, not the records, and
`grep`, `git log` and `ls` answer it the same way. Before this the same pipeline exited 120, an
interpreter-shutdown flush hitting EPIPE, which was no report of findings either.

**Blast radius, measured.** Three callers exist. The two that branch on reg's exit code invoke it
unpiped:

- `hooks/pre-commit-reg-lint.sh`, the blocking gate
- `integrations/claude/reg-hook.sh`, the `PostToolUse`/`UserPromptSubmit` hook

The one that pipes reg does not branch on the status: `skills/reg-curate-docs/SKILL.md` runs
`reg query --json | python3 -c ...`, whose `json.load(sys.stdin)` reads every byte, so no EPIPE is
raised, and the pipeline sits in a `< <(...)` process substitution whose status the shell
discards. Both halves must stay true; either changing puts it inside `reopen_when`.

**What was done.** `main()` flushes stdout inside its `try` so a buffered EPIPE reaches the
handler, and every exception exit points fd 1 at devnull so the shutdown flush cannot raise it
again. `tests/test_reg_pipe.sh` pins it, with fixtures sized to the measured 8409-11465 byte
reproduction window.
