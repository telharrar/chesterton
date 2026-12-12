---
id: ADR-0473
kind: decision
title: The reg tool commands and scan's tool pass print the manifest's parse errors to stderr
disposition: accepted
reason: In the commands that act on the manifest, a line load_tools could not read is a tool silently not checked, or in discover a tool about to be proposed as undeclared. Printing the errors makes that visible; dropping them turns one bad line into a confident wrong answer. The hook stays silent, and lint and doctor report the errors as findings instead.
reopen_when: reg tool list, probe, capture, show, flags or discover, or the tools pass of reg scan, reads the manifest and does not print load_tools' errors to stderr.
supersedes:
  - ADR-0472
affects:
  - reg.py
symbols:
  - reg.py::_spec_for
  - reg.py::_scan_tool_pass
  - reg.py::cmd_tool_discover
  - reg.py::cmd_tool_flags
  - reg.py::cmd_tool_list
  - reg.py::cmd_tool_probe
  - reg.py::cmd_tool_capture
  - reg.py::cmd_tool_show
created: 2026-09-27
updated: 2026-12-12
---

Replaces ADR-0472, whose title and falsifier said "every reg command that loads .reg/tools", which was too broad: the hook, lint, doctor and every `Store.load` caller read the manifest without printing its errors.

**Which commands print.** `load_tools` returns `(specs, errors)` (ADR-0457). `tool list`, `tool probe`, `tool capture`, `tool show`, `tool flags`, `tool discover` and the tools pass of `scan` print each error as `reg: <msg>` on stderr, whatever they do next. `_spec_for` returns the errors beside the spec for this reason: it once discarded them, so a malformed line for the very tool being probed fell back to `ToolSpec(name)` (`--version`, no `version_re`) and printed a different, plausible version with nothing on stderr. `_scan_tool_pass` prints them once, before either renderer, so `scan` and `scan --json` both report them.

**Which do not, by design.**

* `reg hook` reads `st.tools` and never prints `st.tool_errors`: the hook must stay silent in every failure mode, so do not make it print them.
* `reg lint` turns each error into a blocking `parse-error` finding (ADR-0456).
* `reg doctor` reports them as one WARN finding in its `tools` check.
* Other `Store.load` callers (`query`, `new` and the rest) load the manifest with the records and do not act on it.
