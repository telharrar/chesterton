---
id: ADR-0458
kind: decision
title: tool add on an already-declared tool updates only the columns passed on its command line
disposition: accepted
reason: Skipping a declared tool dropped a flag the operator passed and made tool flags' printed remedy inert; overwriting from a whole spec would reset hand-set columns to their non-empty defaults. Updating only the named fields, and returning one change line per altered column, avoids both.
reopen_when: add_tools updates a column its caller did not name, or skips a named one on an already-declared tool, or alters a column without returning a change line.
affects:
  - reglib/tools.py
  - reg.py
symbols:
  - reglib/tools.py::add_tools
created: 2026-09-27
updated: 2026-11-22
---

`fields` names the columns passed on this invocation's command line. Only those are updated on an
already-declared tool; every other column stays as the manifest has it. Both halves are
load-bearing.

**Updating at all.** Skipping an existing name made `reg tool add curl --help-cmd '--help all'`
print "0 added, 1 already declared", exit 0, and drop the flag. `help_cmd` changes what gets
captured, and `tool flags` prints `reg tool add <tool> --sub <sub>` as its remedy, which then did
nothing. Of silent no-op, loud refusal and update-and-report, the silent one is worst: a CLI whose
printed remedy is inert teaches you to stop reading it.

**Leaving unpassed columns alone.** `version_cmd` carries a non-empty default, so overwriting from
a whole spec would make `reg tool add curl --sub any` reset a column set by hand. So the caller
must tell "flag absent" from "flag given as empty": `--help-cmd ''` clears the column, omitting it
preserves it.

**Changes are returned, not printed**, like errors: the library states the fact and the caller
renders it. An update nobody is told about is the silent no-op again. `_UPDATABLE_FIELDS` bounds
the names, so a typo'd field cannot reach `setattr` and invent an attribute.
