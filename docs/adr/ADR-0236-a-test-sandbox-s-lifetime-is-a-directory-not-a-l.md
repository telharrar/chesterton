---
id: ADR-0236
kind: decision
title: A test sandbox's lifetime is a directory, not a list of paths
disposition: accepted
reason: "Registering each sandbox in an array cannot work when the helper that creates it is called as REPO=$(new_repo): the append runs in the command substitution's subshell and dies with it, so the EXIT trap removed nothing. Measured at exactly 24 and 51 leaked directories per run -- one per call site -- and ~2800 fixture repos, 94 MB, left in a shared /tmp."
reopen_when: A suite registers sandbox paths instead of rooting them.
check: grep -rqE '^[[:space:]]*SANDBOXES[+]=' tests/
affects:
  - tests/test_reg_records.sh
  - tests/test_reg_tools.sh
  - tests/_records_lib.sh
  - tests/_tools_lib.sh
  - tests/test_reg_concurrency.sh
  - tests/test_reg_bench_harness.sh
  - tests/run_suites.sh
  - tests/test_run_suites.sh
created: 2026-09-08
updated: 2026-12-12
---

The failure had no symptom inside the suite: both files passed with the cleanup working and with it removing nothing. The array version LOOKS more careful than one parent directory, so it is the shape someone tidies back to.

Rooting every sandbox under one mktemp -d and removing that as a unit fixes the class rather than the instance. Nothing has to be remembered, registered, or survive a subshell, and a helper added later is cleaned up whether or not its author ever heard of this.

One assertion per suite pins it -- that a sandbox lands under the directory the trap removes -- because nothing else can notice. Not the exit code, not the assertion count, not CI.

Registering cleanup targets is sound only where the registration runs in the top-level shell that owns the EXIT trap. A test helper called as REPO=$(new_repo) never is, so tests need the structural answer instead of the bookkeeping one.

2026-11-23 (0.17.1): Python's tempfile ignored the sandbox, leaving about six directories in /tmp a run. Each sandbox now exports TMPDIR into itself, and each suite checks that a Python mkdtemp lands there.

2026-11-23 (0.17.2): the hook's state and error log still went to the real XDG_RUNTIME_DIR from six suites, where reg doctor read a test's deliberate failure as the hook failing. Those suites now root it in their sandbox, and run_suites.sh hands every suite an empty one and fails the run if anything is left in it.
