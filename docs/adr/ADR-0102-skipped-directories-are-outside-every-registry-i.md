---
id: ADR-0102
kind: decision
title: Skipped directories are outside every registry inspection path
disposition: accepted
reopen_when: A file inside a skipped directory is read by an inspection path -- scan, tool flags, tool discover, marker lint, query --file or the hook -- including when a caller names it explicitly.
affects:
  - reg.py
  - reglib/store.py
  - reglib/anchors.py
  - reglib/lint.py
  - tests/test_reg_records.sh
  - skills/decision-registry/SKILL.md
  - skills/decision-registry/SCHEMA.md
  - .reg/config
created: 2026-08-29
updated: 2026-12-26
---

The built-in directory exclusions can be extended per repository with `skip_dirs` in
`.reg/config`. Exact directory-name matching applies at any depth to whole-tree scans,
explicitly supplied scan paths, lint marker traversal, record retrieval and hook lookup. This
keeps generated, installed and vendored trees outside one coherent inspection boundary instead of
fixing only the no-argument scan while pre-commit continues to pass those files explicitly.

Built-in exclusions are always retained. Prefix matching is forbidden because it previously made
`.git` also swallow `.github`. ADR-0251 allows anchors on .reg/config and .reg/tools. Otherwise an anchor that enters a
skipped directory is structurally invalid: lint reports `excluded-anchor` instead of accepting an
anchor the registry has promised not to inspect.
