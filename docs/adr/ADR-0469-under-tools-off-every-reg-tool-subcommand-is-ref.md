---
id: ADR-0469
kind: decision
title: "Under tools: off every reg tool subcommand is refused with exit 2, by one gate in main"
disposition: accepted
reason: "tools: off makes reg tool an invalid invocation for the repository, and a script that runs one must find out; exiting 0 with nothing to show reads exactly like a repository that declares no tools. One gate, keyed on a default the tool parser sets, covers a subcommand added later by its having been added."
reopen_when: "A reg tool subcommand runs under tools: off, the refusal exits with anything but 2, or the gate moves out of main into per-command checks."
supersedes:
  - ADR-0270
affects:
  - reg.py
  - tests/test_reg_tools.sh
  - .reg/config
  - reglib/store.py
  - tests/test_reg_tools_scan.sh
symbols:
  - reg.py::main
created: 2026-09-27
updated: 2026-10-05
---

Moved here from comments in `reg.py` (`_TOOLS_OFF_MESSAGE`, the `tool` parser in `build_parser`, and the gate in `main`) on 2026-09-27.

**One site.** `build_parser` sets `tool_subsystem=True` on the `tool` parser. argparse applies an intermediate parser's defaults to the namespace its own subparsers fill, so every subcommand under `tool` carries it, and `main` refuses them all in one place with `_TOOLS_OFF_MESSAGE`. A per-command check was eight copies, and the copy that gets forgotten is a command that quietly keeps working on a repository that switched the subsystem off. `tests/test_reg_tools_scan.sh` (section `tools: off`) pins probe, discover and add as refused, and the exit code as 2.

**Exit 2, not 0.** `tools: off` makes `reg tool` a usage error for this repository. Exit 0 with no output is the silent degradation reg exists to refuse, and would read identically to a repository that declares no tools.

**After the root is known, inside main's try.** The answer is in that repository's config, so the gate cannot run earlier; inside the `try`, a malformed `.reg/config` is reported as the one-line frontmatter error every other command gives, not as a traceback naming the gate.

**It reads `Config.tools_mode`, not `store.tools_enabled`.** `tool add` must run on a repository with no manifest yet and must still refuse under `off`, where `tools_enabled` would answer False for the wrong reason (ADR-0270).
