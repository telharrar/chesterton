---
id: ADR-0467
kind: decision
title: A declared help_cmd replaces the default help spellings for the root help, never extends them
disposition: accepted
reason: help_cmd exists because a default help can be knowingly partial (curl --help is 17 lines against 259 for --help all). Falling through to --help when the declared spelling prints nothing would silently produce the abridged capture the declaration exists to reject.
reopen_when: _help_spellings returns the default spellings, or anything beyond the declared one, for a tool with a help_cmd; a subcommand is captured with the declared help_cmd; or an unsplittable help_cmd yields spellings instead of None.
affects:
  - reglib/tools.py
symbols:
  - reglib/tools.py::_help_spellings
created: 2026-09-27
---

Moved here from the module docstring and the `_help_spellings` docstring in `reglib/tools.py` on
2026-09-27, split out of ADR-0459 (which keeps only the shape rule for the column's values).

A capture can be honest about its version and still be a knowingly partial record of the contract:
`curl --help` is seventeen lines and says "This is not the full help ... for all options use --help
all", which is 259 lines. Every check that reads the short capture as complete reports real flags as
invented. So `help_cmd` names the fuller spelling.

**Replaces, never extends.** An empty `help_cmd` means the default spellings (`--help`, `-h`,
`help`), in order, first one that answers. A declared one is the only spelling tried: falling
through to `--help` when `--help all` says nothing would produce the abridged capture, silently.

**Root only.** A subcommand keeps its own default help argument, because the one spelling declared
for the tool is not evidence about `tool sub`: where it is wrong there, the sub's help comes back
empty and the file silently goes missing from a capture that still looks complete.

**Unsplittable is None, not a fallback**, like `bad-version-command`: nothing can run it on any
machine, and the manifest is the only fix. `capture()` reports it as `bad-help-command`.
