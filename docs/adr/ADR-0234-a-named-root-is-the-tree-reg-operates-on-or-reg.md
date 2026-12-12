---
id: ADR-0234
kind: decision
title: A named --root is the tree reg operates on, or reg refuses
disposition: accepted
reason: An explicit --root that is only a starting point can silently resolve to a different tree; reg lint --root <subdirectory> linted all 205 records of the whole repo and exited 0, discarding the scope the caller named with nothing in the output saying so.
reopen_when: The upward search from a named root returns.
check: python3 -B reg.py --root reglib query --file store.py >/dev/null 2>&1; test $? -ne 3
affects:
  - reglib/store.py
  - reg.py
  - tests/test_reg_tools.sh
  - tests/test_reg_tools_scan.sh
created: 2026-09-08
updated: 2026-11-22
---

`reg --root` does two things: `main()` chdirs to it, git -C style, and each subcommand resolves the tree the records are read from. Computed separately, they disagreed exactly when `--root` named a directory below a repository root. `resolve_root` now uses a named root as given or refuses it, naming the path; the upward search remains the default when no `--root` is passed, which is how the pre-commit lint hook runs.

A hang had its own fix: an empty `/tmp/.git` passed the old `os.path.exists` test, so the marker scan opened twelve thousand entries. `_is_git_dir` now requires `.git` to be a file (worktrees, submodules) or a directory holding `HEAD`.

The cost, most likely to be re-litigated: the old behaviour was a working git -C. `reg --root <repo>/reglib query --file store.py` returned the records anchored to `reglib/store.py`; it now exits 3. Wanting that back is asking for the upward search: omit `--root` and cd instead, or reopen this.

The refusal must explain itself. `_resolve_root_or_die` is the single copy, replacing eight inline ones that printed 'no repository here' and named neither the path nor the flag. `cmd_scan` (falls back to cwd) and `cmd_hook` (exits 0 in silence) deliberately do not use it: a hook that breaks an edit because its own root lookup failed is worse than one that says nothing.
