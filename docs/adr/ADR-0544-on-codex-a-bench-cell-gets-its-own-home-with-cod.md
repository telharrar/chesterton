---
id: ADR-0544
kind: decision
title: On codex, a bench cell gets its own HOME with CODEX_HOME inside, reg hook on the prompt and apply_patch, and read is not measured
disposition: accepted
reason: CODEX_HOME alone left ~/.agents/skills, where reg setup skills links the registry skill, and the login shell's dotfiles reaching bare. The hook bypasses trust in every arm, since Codex skips an unapproved hook silently. Codex has no Read tool, so read is null, not a structural 0.
reopen_when: Codex gains a file-reading tool, stops reading ~/.agents/skills or HOME's shell dotfiles, a hooked cell's hook-out.log is empty although the transcript shows an apply_patch file_change, or a cell's transcript reports a project instruction file loaded only in part.
affects:
  - reglib/harness/codex.py
  - tests/test_reg_bench_harness.sh
  - tests/fixtures/codex/**
symbols:
  - reglib/harness/codex.py::CodexHarness
created: 2026-11-23
updated: 2026-12-07
---

Verified with probes on codex-cli 0.171.0 (2026-11-23), using the adapter's flags: a workspace AGENTS.md reached the reply; hooks in a fresh CODEX_HOME fired on UserPromptSubmit and on PostToolUse for apply_patch, and both contexts reached the reply; the edit landed under --sandbox workspace-write. An edit made with sed in the shell fired no hook, as a Bash edit fires no Edit hook on Claude. codex exec reads stdin until EOF; the runner passes /dev/null. The fixture is tests/fixtures/codex/exec.jsonl.

2026-11-25: the first Codex smoke run tripped stop condition 2. Codex loaded only 32768 of 269588 bytes of AGENTS.md, so the agents block, which follows repository A's own instructions, never reached the model. Every arm now passes -c project_doc_max_bytes=8388608. A probe agents cell then loaded the whole file and quoted the task's record id (`ADR-0722` in repository A) back.
