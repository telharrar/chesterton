---
id: ADR-0106
kind: decision
title: docs/help is excluded from the whitespace fixers because a capture is verbatim
disposition: accepted
reopen_when: Either fixer stops excluding docs/help.
check: out=$(bash tests/test_reg_tools.sh 2>&1); rc=$?; ! { test "$rc" -eq 0 && grep -q 'excluded from BOTH whitespace fixers' <<<"$out"; }
affects:
  - .pre-commit-config.yaml
  - reglib/tools.py
  - tests/test_reg_tools.sh
created: 2026-08-30
updated: 2026-11-22
---

A capture is a verbatim record of what a foreign binary printed, and its sibling `meta` carries
a sha256 of those exact bytes. Trailing whitespace and a missing final newline are part of the
record, not defects in it.

`pre-commit`'s `end-of-file-fixer` and `trailing-whitespace` hooks rewrite files on `git add`.
Applied to `docs/help/` they would make the digest wrong and, worse, make the stored capture
differ from what the tool prints, undetectably to anyone reading the file afterwards. Both hooks
therefore exclude `docs/help/`.

The exclusion looks harmless because most tools are clean: `git`, `jq`, `curl` and `python3`
carry no trailing whitespace. But of 12 captures in one measured tree, four would be rewritten
without it -- `find`, `systemctl` and `tar` (one line each) and `wget` (three) -- and a survey of
`/usr/bin` found 16+ such binaries.

To mutation-test this, simulate a fixer against `wget`, not `jq`: on a clean capture the
assertion stays green for the wrong reason.

`tests/test_reg_tools.sh` asserts the exclusion against `.pre-commit-config.yaml` directly, and
separately asserts that a capture round-trips byte-identically. It takes both: an exclusion that
is present but a capture that normalises on write would pass the first and break the premise.
