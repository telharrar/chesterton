---
id: ADR-0568
kind: decision
title: The wheel is the distribution chestertons-fence and installs reg.py as the module chestertons_fence; the command stays reg
disposition: accepted
reason: On PyPI the name chesterton belongs to an unrelated project, and PyPI's reg installs a top-level reg module, so a shared environment would break whichever of the two landed second. chestertons-fence reads as the saying the project is named after, and it was free. The command, the repository and the .reg/ files keep their names.
reopen_when: The project is renamed as a whole, so the command or the .reg/ directory change too, or chestertons_fence is found installed by another distribution.
supersedes:
  - ADR-0559
affects:
  - pyproject.toml
  - reglib/shipped.py
  - tests/test_reg_wheel.sh
  - README.md
symbols:
  - reglib/shipped.py::cli_path
created: 2026-12-12
---

Renamed from chesterton-fence (ADR-0559) on 2026-12-12, before the first upload to PyPI, when a rename cost one release and no user had installed from PyPI. An install made under the old name, from the repository, is removed once with `uv tool uninstall chesterton-fence`, since both provide the reg command.

Alternatives considered:

- **Keep chesterton-fence.** Also free, but it drops the possessive the saying has.
- **Register both names.** It would keep a lookalike off PyPI, but a second project is one more thing to maintain for a project this size.

The module name follows the distribution's, so nothing else on PyPI can claim it. The checkout keeps reg.py, and in the wheel hatch's force-include copies it to chestertons_fence.py. tests/test_reg_wheel.sh checks the wheel's name, that its top level is chestertons_fence.py and reglib only, and that the bench and the harnesses drive the installed copy.
