---
id: ADR-0247
kind: decision
title: The nearest git root bounds discovery; an ancestor registry never captures a nested repository
disposition: accepted
reason: "find_repo_root preferred an ancestor .reg/config and kept .git only as a whole-ascent fallback, so a checkout nested inside a repo that has a registry was captured by it: a record written in the child was allocated from the parent's counter and filed in the parent's directory, anchoring a path the parent does not contain."
reopen_when: The upward walk passes a git root that has no .reg/config.
check: "! bash tests/test_reg_paths.sh 2>&1 | grep 'nested:' >/dev/null"
affects:
  - reglib/store.py
  - reg.py
  - .reg/config
created: 2026-09-10
updated: 2026-11-22
---

The walk returns the first directory, from the start upward, holding either `.reg/config` or a
real `.git`, and returns None at the filesystem root having seen neither.

A git repository without its own `.reg/config` is a valid root and runs on `Config`'s defaults.
`reg init` gives it an explicit config; it is not a precondition, and nothing gates a command on
the config file existing.

Rejected: refusing there with "run 'reg init'". It would turn `reg lint` in a fresh checkout from
"0 record(s), no findings" into a refusal, and the fault fixed is which tree is chosen, not
whether it was initialised.

Root resolution happens once, in `main` in reg.py. `init` declares `needs_repo=False` and resolves
through `_resolve_root_for_init`, which refuses an empty `--root` or a missing path and creates
nothing above the directory given. Every other command uses `store.resolve_root`; only `hook`
turns a failure into a silent exit 0, because any output inside an editing turn breaks the edit.

An explicit `--root` is still authoritative and still refused when it is not a repository
(ADR-0234). This bounds only the upward search when `--root` is absent.
