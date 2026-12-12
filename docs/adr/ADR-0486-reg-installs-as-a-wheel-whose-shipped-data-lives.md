---
id: ADR-0486
kind: decision
title: reg installs as a wheel whose shipped data lives under reglib/_data, chosen by layout rather than by probing
disposition: accepted
reason: A checkout, a pre-commit clone and a machine-setup deploy keep patterns/, langsets/, toolsets/ and bench/ beside reg.py. A wheel cannot put them at the site-packages root without claiming four generic top-level names, so it carries them inside the package, and one resolver picks the layout by whether reglib/_data exists.
reopen_when: A layout ships that holds both reglib/_data and the sibling directories, or reg gains a shipped directory the resolver does not name.
affects:
  - pyproject.toml
  - reglib/shipped.py
  - tests/test_reg_wheel.sh
  - reg.py
  - reglib/langset.py
  - reglib/tools.py
  - README.md
  - reglib/bench.py
created: 2026-10-02
updated: 2026-12-11
---

Alternatives considered:

- **Move the directories into the package for every layout.** This changes the path that the pre-commit hooks, a machine-setup deploy and every suite rely on, all to serve a single install method.
- **Probe each directory: beside reg.py if present, else `_data`.** A stray `site-packages/patterns` from another distribution would then answer for a wheel. In a checkout, a missing directory would quietly fall through to somewhere else.
- **A zipapp or a curl-and-run script.** Either one is a second artifact to release, and the first also needs `importlib.resources`.

The cost is one marker directory whose presence selects the layout. A checkout must never contain `reglib/_data`, and nothing in the repository creates it.

Built by hatchling from pyproject.toml; `uv tool install` and `pipx install` take it from a git tag. The wheel holds `reg.py` (the `reg` console script is `reg:main`), the `reglib` package, and `reglib/_data/{patterns,langsets,toolsets,bench}`. `reglib/shipped.py` is the one resolver; `PATTERNS_DIR`, `BENCH_TASKS_DIR`, `langsets_dir()` and `toolsets_dir()` all go through it.

`reglib/bench.py` still finds `reg.py` beside the `reglib` package, which holds in a wheel too, because `reg.py` is installed there as a module.

`tests/test_reg_wheel.sh` builds the sdist and a wheel from it, installs the wheel with `uv tool install` into a sandbox, and checks each shipped directory from a repository outside the checkout.

## 2026-10-02: two more shipped directories

0.4.2 adds the `integrations` and `skills` directories to the wheel (`reg setup claude`, ADR-0491). They resolve through the same `shipped_dir`, and tests/test_reg_wheel.sh checks both.
