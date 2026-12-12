---
id: ADR-0255
kind: decision
title: "scan_exclude separates 'not code' from 'not inspected'"
disposition: accepted
reason: "langset: answers one question -- what an extensionless, shebang-less file IS -- and one answer cannot be right for .bashrc and .gitkeep at once. Set to shell, it scanned 32 fallback-decided files in one tree: 11 shell dotfiles (the benefit) and 21 non-code files, .env among them, whose lines a finding would print. skip_dirs cannot express this: a skipped tree is outside anchoring and lint too."
reopen_when: A file scan_exclude names is opened by an advisory pass.
check: "! python3 -B reg.py scan -v LICENSE NOTICE 2>&1 | grep -q 'in 0 scanned file'"
affects:
  - reglib/store.py
  - reglib/anchors.py
  - reg.py
  - .reg/config
  - skills/decision-registry/SCHEMA.md
created: 2026-09-11
updated: 2026-11-22
---

Three boundaries, each narrower:

| key | linted | anchorable | markers read | read as code |
|---|---|---|---|---|
| `skip_dirs` (ADR-0102) | no | no | no | no |
| `marker_exclude` | yes | yes | no | yes |
| `scan_exclude` | yes | yes | yes | **no** |

`scan_exclude` is honoured by `reg scan`, `tool flags`, `tool discover` and the hook's tools
block. It is applied in the shared resolver (`_inspect_targets` / `_resolve_inspect_paths`) on
both the tree walk and the typed paths pre-commit passes.

Shipped defaults: `docs/help/**`, because captured help quotes invocations and the registry would
report on itself; and `**/.env`, whose lines a finding prints to the terminal and pre-commit log.
A written key replaces the default, so `init` writes both out. This repository's list lives in
`.reg/config`, each entry with its reason.

Rejected: a basename heuristic in `langset_for_path`, a second unmaintained list invisible from
the config; and giving the `meta` sidecar an extension, a format change for a one-line config
problem.

Over the 32 fallback-decided files, the first list lost zero findings and the 11 shell dotfiles
were still scanned. Every entry is measured before it is written; one added on its name alone is how
the list would start hiding code.

`reg doctor`'s langset check names the fallback-decided files and proposes nothing: a `.vimrc` is
not shell but is code, and excluding it is a different decision.
