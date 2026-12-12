---
id: ADR-0464
kind: decision
title: tool_ignore adds to the shipped trivial set and never replaces it, and an unreadable trivial set is reported
disposition: accepted
reason: A project that could replace the floor would silently start proposing cat forever, and whoever sees that output stops reading discover. Losing trivial.conf degrades the report without invalidating it, so it is returned as an error rather than raised, and never swallowed.
reopen_when: tool_ignore can remove a name from the shipped trivial set, a per-project trivial.conf is read, or an unreadable trivial.conf produces no message.
affects:
  - reglib/tools.py
  - reg.py
  - .reg/config
symbols:
  - reglib/tools.py::load_trivial
created: 2026-09-27
updated: 2026-09-27
---

Moved here from the `load_trivial` docstring in `reglib/tools.py` on 2026-09-27.

**Additive rather than replacing, and that is the load-bearing word.** The one way to break
`tool discover` is to let a project switch the floor off while believing it has only added to it:
it then proposes `cat`, `ls` and `echo` on every run, nobody reads the output, and the check reports
nothing forever while appearing to work.

**An unreadable trivial.conf is reported** on the same `(values, errors)` channel `load_tools` uses,
and reported rather than raised because losing the denylist degrades the report without
invalidating it. What it must never do is degrade in silence.

**No `root` parameter.** The toolsets directory is reg's own, not the project's; a per-project
trivial.conf would be a second place to look for the same fact, and `tool_ignore` in `.reg/config`
is already the project-level knob. `REG_TOOLSETS_DIR` exists so tests never read the shipped set.
