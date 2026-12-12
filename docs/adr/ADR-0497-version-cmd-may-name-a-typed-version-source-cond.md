---
id: ADR-0497
kind: decision
title: version_cmd may name a typed version source, conda-pkg or git-rev; free shell is refused, not gated
disposition: accepted
reason: Two declared tools print no version, and a capture is keyed on one. A typed source reads the version from the environment or the checkout instead of the tool. Free shell (sh:) would run repository-supplied code on every probe, and both real uses fit the typed forms, so it is refused rather than put behind an opt-in like reg verify (ADR-0279).
reopen_when: A consumer declares a tool whose version neither conda-pkg nor git-rev can read; or ambiguous-version or version-command-failed is returned for a tool probed through its own version flag.
affects:
  - reglib/tools.py
  - reg.py
  - tests/test_reg_tool_locations.sh
created: 2026-10-03
updated: 2026-11-22
---

A `version_cmd` whose first word is `<source>:` names a version source, not arguments to the tool:

- `conda-pkg:<package>` reads `conda-meta/*.json` in the environment holding the resolved binary (`<prefix>/bin/<tool>`), keeps the records whose `name` equals `<package>` exactly, and takes their `version`. Exact names, not the glob `<package>-*.json`, because `eggnog-mapper-*` also matches `eggnog-mapper-data`. Measured at 1.2 ms.
- `git-rev:<dir>` runs `git -C <root>/<dir> describe --always --dirty`. `-dirty` is kept: a modified checkout must not file its help under the clean revision. GIT_DIR, GIT_WORK_TREE, GIT_INDEX_FILE and GIT_COMMON_DIR are dropped from its environment, so a caller's git state (reg under a git hook) cannot point it at another repository or index.

With `version_re`, the source's text goes through `normalize_version` like tool output. The meta records `version_source` (the declared `version_cmd`) and `version_raw` (the conda-meta file, or the describe line).

**Two causes, for these sources only.** `ambiguous-version`: records named `<package>` disagree; both are named, nothing is chosen. `version-command-failed`: the source cannot be read here (no `conda-meta/` beside the binary, git exited non-zero). Neither applies to a tool asked through its own flag: `curl --version` prints five distinct versions and must still read as 8.5.0, and a tool printing usage has a wrong `version_cmd`, which `no-version-in-output` already says.

**Free shell.** Any other `<word>:` prefix, `sh:` included, is `bad-version-source`, refused at write and never run at probe. An opt-in like `reg verify`'s was rejected: `reg tool probe` and `capture` run far more often, and nothing needs it.
