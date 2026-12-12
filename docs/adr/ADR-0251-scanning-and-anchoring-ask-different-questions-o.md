---
id: ADR-0251
kind: decision
title: Scanning and anchoring ask different questions of the skip list
disposition: accepted
reason: "SKIP_DIRS holds .reg and path_is_skipped answered one question for both scanning and anchoring, so excluded-anchor -- a BLOCKING lint error -- refused 'affects: .reg/config' and query --file .reg/config returned nothing. The argument for a skip_dirs entry could only be filed where it does not govern. norm_rel's docstring had promised otherwise all along."
reopen_when: A third path joins ANCHORABLE_IN_SKIPPED, or a config key starts subtracting from the built-in list.
check: out=$(bash tests/test_reg_records.sh 2>&1); rc=$?; ! { test "$rc" -eq 0 && grep -q 'un-anchorable' <<<"$out"; }
affects:
  - reglib/anchors.py
  - .reg/config
  - reglib/lint.py
  - reglib/store.py
  - skills/decision-registry/SCHEMA.md
created: 2026-09-11
updated: 2026-11-22
---

`path_is_skipped` and `skipped_dir_in_path` take `for_anchor`, with no default that covers both
callers. Four sites pass it: the linter's `affects` and `symbols` checks, the prose pass that
proposes anchors, and `Store.for_path` (retrieval). Every inspection path -- `_inspect_targets`,
`reg scan`, the hook's tools block -- leaves it False, so `.reg` is never read as source.

The exemption is a fixed pair, not a knob: `ANCHORABLE_IN_SKIPPED = (".reg/config", ".reg/tools")`.
Both are files with nothing nested under them, so the prefix match is insurance: a later layout
putting something under one inherits the exemption instead of a blocking `excluded-anchor`. A glob
matching either (`.reg/*`) is admitted, and the existence listing knows the two files, so it does
not die as `dangling-glob`. A glob matching neither (`.reg/langsets/*`) is refused.

These two earn it because they are configuration, which is what decisions get made about. **The
built-in skip list stays additive only**: nothing subtracts from `skip_dirs`, or "is this path
inspected" would differ per checkout (ADR-0102).

A visible consequence, not a defect: `unanchored-body-path` now proposes anchors for these paths,
so nine records discussing them began warning. They are true findings.

Rejected: a config key to un-skip a directory (per-checkout boundary, for a need of two fixed
files); dropping `.reg` from SKIP_DIRS (megabytes of vendored help, and records scanned as prose);
an `anchorable_paths` list in `.reg/config` (same per-checkout problem, and a second place to
drift).
