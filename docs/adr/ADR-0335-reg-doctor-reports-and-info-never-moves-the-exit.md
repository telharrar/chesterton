---
id: ADR-0335
kind: decision
title: reg doctor reports, and info never moves the exit code
disposition: accepted
reason: "A doctor reports and never repairs; reg had none, so nothing answered whether render_targets was set, the budget baseline stale, or the retrieval hook crashing. Four severities, and info -- a deliberate configuration, a tool the local machine lacks -- must never move the exit code: a permanent rc=1 on a shipped default is how a check teaches you to stop reading it."
reopen_when: A check that today reports info becomes something a repository must act on, so the info/warn split stops matching what a reader can do about the finding.
check: bash tests/check-suite.sh tests/test_reg_doctor.sh
affects:
  - reglib/doctor.py
  - tests/test_reg_doctor.sh
created: 2026-09-18
updated: 2026-12-26
---

The severity split is the whole design. `warn` is drift one command clears: a stale baseline,
rendered files out of date. `fail` is something silently not working: a langset with no rules, a
hook writing tracebacks nobody reads. `info` is a fact that is not a defect, the level that had to
be invented: `render_targets` unset is a decision, and a doctor returning 1 forever over it is a
doctor nobody runs.

`doctor.run` is passed the hook's state directory, the path it would occupy, and a closure that
renders and diffs the rules files, because library modules do not import `reg.py` (the shape of
`render.plan(store, targets, piece_fn)`).

`check_tools` imports `tools` locally, after its early returns, because `reg.py` imports `doctor`
eagerly. A top-level import would put `tools` in the path of `lint`, `query`, `hook` and `new`,
and the external-tool suite asserts each of those still runs with a broken `tools.py`.

"Reports, never repairs" holds for a `mkdir` too, so `_hook_state_dir` does not create what it
resolves, and `_hook_state_path` separates two facts once both `None`: nothing there (`info`) and
something refused for ownership or mode (`warn`).

Out of scope: whether an installed reg matches some checkout (a question for its installer);
whether the hook is wired at all (harness config reg does not read; `hook-state` reports the
evidence); anything `reg lint` blocks on, where doctor prints one line pointing back at lint.
