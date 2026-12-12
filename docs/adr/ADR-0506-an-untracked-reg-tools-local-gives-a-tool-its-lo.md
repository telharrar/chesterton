---
id: ADR-0506
kind: decision
title: An untracked .reg/tools.local gives a tool its location on one machine, and is never followed by the declared one
disposition: accepted
reason: The shared manifest can name only portable places (ADR-0496), and a tool installed under a host-specific prefix such as /opt had no location at all. A per-repository file the repository's own setup can write fits better than an environment variable per tool, whose name would need a mangling rule for '.', '+' and '-'.
reopen_when: A tool's location differs per machine in a way one row per repository cannot say (per user, per checkout), or a consumer commits .reg/tools.local and another machine resolves a tool through a row written for a different host.
affects:
  - reglib/tools.py
  - reglib/doctor.py
  - reg.py
  - tests/test_reg_tool_locations.sh
  - skills/decision-registry/TOOLS.md
symbols:
  - reglib/tools.py::resolve
  - reglib/tools.py::load_local_locations
created: 2026-10-03
updated: 2026-12-07
---

ADR-0496 gave `.reg/tools` the locations every machine can spell: PATH, `conda:<env>` and
`repo:<dir>`. A tool at a prefix only one host has (a vendored tool under /opt) could not be declared.

`.reg/tools.local`, untracked, holds one `name<TAB>location` row per tool, read only by
`tools.resolve` (probe, capture, doctor).

- **A row replaces the declared location here.** Any column-2 value, or a directory holding the
  binary, absolute or under `~/`, a form the shared manifest refuses.
- **No fallback.** A row whose place lacks the tool is `location-missing`, never followed by the
  declared location or PATH.
- **Nothing guessed.** An empty location or two rows for one name make the tool `bad-location`.
  An unreadable file is `location-unreadable` for every tool, since reading it as absent could pick
  the wrong environment (ADR-0457).
- **Recorded.** A capture through a row writes `location_from: .reg/tools.local` in its meta.
- **Shown** by `reg tool list` (`here:<location>`), `reg tool show` and `reg doctor`.
- **Not linted**: a commit gate must not depend on a file the commit does not carry.
- **May name an undeclared tool**, for `reg tool capture` evaluating one before declaring it.

Rejected: an environment variable per tool (names hold `.`, `+`, `-`, needing a mangling rule, and
setup could not write it); a host-wide `~/.config/reg/tools.local` (one repository's answer applied
to all); absolute paths in `.reg/tools` (wrong on every other machine).

Not enforced: that the file stays untracked. The resolver runs no git; TOOLS.md says to keep it out.
