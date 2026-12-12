---
id: TODO-0354
kind: deferred
title: The reg CLI resolver is copied into all three shipped pre-commit hooks
disposition: done
reason: _reg_bin is byte-identical in pre-commit-reg-lint.sh, pre-commit-reg-scan.sh and pre-commit-reg-render.sh. What differs is only the policy when it FAILS -- lint blocks, scan shrugs, render blocks -- so the lookup order itself is one fact stored three times, and a change to it now has to be made three times or it is wrong somewhere.
reopen_when: Someone replaces the copies with a shared sourced file, breaking a lone vendored hook, or a hook in hooks/ resolves the CLI other than through _reg_bin and so escapes the identity test.
check: "! bash tests/test_reg_hook_resolver.sh >/dev/null 2>&1"
affects:
  - hooks/*.sh
  - tests/test_reg_hook_resolver.sh
created: 2026-09-19
updated: 2026-11-22
---

Closed by decision: the copies stay. Each hook stays a single file that works when vendored,
hand-copied out of the repository or wired by absolute path, which is the case the resolver's
third branch exists for. A `hooks/_reg_hook_lib.sh` the three scripts source would add a failure
mode none of them has: a hook that cannot find its own library.

What is duplicated is small and stable: `$REG_BIN`, then `hooks/../reg.py`, then `reg` on `PATH`.
What differs, what each hook does when resolution fails, is documented at each site because it
differs.

What made the duplication a defect was that a change to one copy went unnoticed, and that is now
caught. `tests/test_reg_hook_resolver.sh` extracts `_reg_bin` from every hook script at runtime and
requires the same bytes (a fourth hook is included automatically), pins the lookup order, and
proves itself on a planted divergence.
