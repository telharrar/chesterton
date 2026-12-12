---
id: ASMP-0487
kind: assumption
title: The wheel's top-level module name reg collides with nothing in the environment it is installed into
disposition: eliminated
reason: The wheel no longer installs a top-level module named reg. It installs reg.py as chesterton_fence (ADR-0559), a name only this distribution can own, so a shared environment with PyPI's unrelated reg holds both.
reopen_when: The wheel installs a top-level module named reg again.
affects:
  - pyproject.toml
created: 2026-10-02
updated: 2026-12-07
---

The `reg` console script (`reg:main` in pyproject.toml) relies on it. So does every suite and install pre-flight that runs `import reg`.

If it is false, whichever of the two `reg` modules lands second overwrites the other in site-packages, and the CLI, or the other project, fails on import. You would notice through the first `reg` invocation's ImportError or AttributeError, or through `pip check`.

TODO-0332 kept `reglib` as the only name reg adds to `sys.path`. This record covers the separate question of what the wheel installs.
