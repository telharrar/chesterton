---
id: ADR-0496
kind: decision
title: Column 2 of .reg/tools declares where a tool lives, and a declared location never falls back to PATH
disposition: accepted
reason: Only PATH was searched, so a tool installed only in a conda env read as not-installed, and a tool in several envs was probed and captured from whichever PATH listed first, with no warning. The dead policy column (ADR-0456) takes the locator, so no column shifts and every existing manifest reads as before.
reopen_when: A declared location resolves through PATH when it is missing; or a consumer needs a location that conda:<env> and repo:<dir> cannot express (a host-specific prefix), which is the deferred override.
affects:
  - reglib/tools.py
  - reglib/doctor.py
  - reg.py
  - tests/test_reg_tool_locations.sh
created: 2026-10-03
updated: 2026-12-07
---

**Measured** by a consumer on 2026-10-03: 9 of one repository's 18 declared tools, and 15 of
another's 23, live only in conda environments and read as `not-installed`. Six live in several
environments (one of them in five, at different versions), where PATH order silently picked the copy
captured -- help from the wrong environment filed under the right name.

**Column 2:**

- `any`, `path`, `pin`, `unversioned`, `-` or absent: search PATH. Old `policy` values read
  as before.
- `conda:<env>`: that conda or mamba environment's `bin/`, found from `~/.conda/environments.txt`,
  `CONDA_ENVS_PATH`/`CONDA_ENVS_DIRS` and the `envs/` of the root `CONDA_EXE` or
  `MAMBA_ROOT_PREFIX` names; an environment holds `conda-meta/`. Nothing is run. `conda:base` is
  the root.
- `repo:<dir>`: relative to the repository root; absolute paths and `..` are refused.

Anything else is refused at read (ADR-0457) and by `tool add --location`.

**No fallback.** A missing location, or one without the tool, is `location-missing` (capture
skips it, doctor reports info). An env name matching two environments is `ambiguous-location`, a
failure naming both. Neither consults PATH, nor does `.reg/tools.local` (ADR-0506). A capture's
meta names its `location`.

**Why column 2.** `note` runs to end of line, so a new column before it would shift every note
(ADR-0459); column 2 was read by nothing. Cost: an older reg ignores it and searches PATH, so
deploy this release first.

**Rejected:** a separate locations file; searching every conda env for an
undeclared tool (choosing among copies is the bug).
