---
id: ADR-0559
kind: decision
title: The wheel is the distribution chesterton-fence and installs reg.py as the module chesterton_fence; the command stays reg
disposition: superseded
reason: On PyPI the name chesterton belongs to an unrelated project, and PyPI's reg installs a top-level reg module, so a shared environment would break whichever of the two landed second. chesterton-fence is free and keeps the idea in the name. The command, the repository and the .reg/ files keep their names.
reopen_when: The project is renamed as a whole, so the command or the .reg/ directory change too, or chesterton_fence is found installed by another distribution.
superseded_by: ADR-0568
affects:
  - pyproject.toml
  - reglib/shipped.py
  - tests/test_reg_wheel.sh
  - README.md
symbols:
  - reglib/shipped.py::cli_path
created: 2026-12-07
updated: 2026-12-12
---

Alternatives considered:

- **Keep the distribution name chesterton.** Taken on PyPI by an unrelated project with a similar pitch.
- **cton.** Free, but it says nothing and is hard to pronounce.
- **Move reg.py into reglib/ in the wheel.** Running reglib/<file>.py as a script puts reglib/ itself on sys.path, so every module in it becomes a top-level name in the bench's cells.
- **Rename the whole tool.** 1,872 command mentions in 299 files, plus .reg/config in every consumer repository, the pre-commit hook ids, the agent hook entries and the benchmark's strip. A day or two over several releases.

The checkout keeps reg.py, so the pre-commit clone, the Action and the test suites are unchanged. In the wheel, hatch's force-include copies reg.py to chesterton_fence.py, and reglib.shipped.cli_path picks the file by the same _data marker as shipped_dir (ADR-0486). The bench and every harness run the CLI through it. tests/test_reg_wheel.sh checks the wheel's name, that its top level is chesterton_fence.py and reglib only, and that the bench and the harnesses drive the installed copy.

Three names now: Chesterton (the project), reg (the command) and chesterton-fence (the package). The maintainer accepted that on 2026-12-07.
