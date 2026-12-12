---
id: FLBK-0253
kind: fallback
title: The scan hook ignores an unusable REG_BIN and scans with whatever it finds
disposition: accepted
reason: "REG_BIN naming a path that is not a file cannot be honoured, and the two hooks answer that differently on purpose: the lint hook exits 1 naming it, while this advisory pass keeps exit 0 and falls through to the sibling reg.py or a reg on PATH. What was hidden was the fall-through itself -- the output was byte-identical to an honoured override. One stderr line now names both."
reopen_when: The scan hook grows a strict mode, or its findings start gating anything (a CI job failing on the count, a required review). At that point it is a gate, and a gate that silently swaps its CLI must block like the lint hook does.
check: out=$(bash tests/test_reg_records_gate.sh 2>&1); rc=$?; ! { test "$rc" -eq 0 && grep -q 'missing REG_BIN' <<<"$out"; }
affects:
  - hooks/pre-commit-reg-scan.sh
  - tests/test_reg_records.sh
  - tests/test_reg_records_gate.sh
created: 2026-09-11
updated: 2026-10-05
---

## What it hides

Nothing, since the stderr line landed. Before it: that `REG_BIN` named a CLI which
was not the one that ran. `_reg_bin` tests `-f "$REG_BIN"` and falls through when
it fails, so a path that had moved -- a deploy relocated, a checkout deleted, a
typo -- produced exactly the output of a successful override.

## Blast radius

Bounded, and smaller than the lint hook's. This pass reports a count and never
changes the commit's fate, so the worst case is heuristics run by a CLI of a
different vintage: a langset the operator's CLI carries and the substitute does
not, and the count comes out lower. It cannot make a commit pass that should
have failed, which is exactly why the exit code is left alone.

## Why not just block (the argument the `reason` field is short for)

Because the exit code is the whole distinction between the two hooks, and it is
load-bearing. Class 2 heuristics have an irreducible false-positive rate -- a
`2>/dev/null` on a liveness probe is correct, and no regex separates that from
one hiding a real failure. A blocking Class 2 pass teaches a suppression, the
suppression becomes reflex, and the check then reports zero forever. Making it
block for one specific reason would not be a small exception: pre-commit shows
a failed hook the same way whatever the reason.
