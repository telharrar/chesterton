---
id: ADR-0457
kind: decision
title: A .reg/tools line that cannot be read as declared is reported and skipped, and tool add will not rewrite over it
disposition: accepted
reason: Guessing at a half-parsed declaration is how a tool silently stops being checked, and rewriting the file from what parsed deletes the line that did not. So a bad line is refused on the (specs, errors) channel, names are validated at read and at write, and add_tools writes nothing while load_tools reports anything.
reopen_when: load_tools accepts a line it cannot read as declared, reads an existing but unreadable or undecodable manifest as absent or with lenient decoding, a name or help_cmd is validated on only one of read and write, or add_tools writes while load_tools reports an error.
affects:
  - reglib/tools.py
  - reg.py
symbols:
  - reglib/tools.py::load_tools
  - reglib/tools.py::add_tools
  - reglib/tools.py::is_valid_name
created: 2026-09-27
updated: 2026-11-22
---

**A malformed line is reported and skipped, never guessed at**, on the `(specs, errors)` return
`load_langset` uses.

**The name column.** A single-column line means "every default", but only when it is a name.
Without the check, `garbage with no tabs here` parsed as a tool and the next `tool add` re-dumped
it as a well-formed row, laundering a typo into a declaration. `_VALID_NAME` is deliberately
conservative: refusing a real executable costs a one-line widening; a malformed line accepted as
a tool fails later at capture with nothing pointing back.

**Refused at read AND at write.** `is_valid_name` and `is_valid_help_cmd` are exported so the CLI
refuses a bad value when typed. Validating only on read would let `tool add 'bad name'` write a
manifest that `add_tools` then refuses to rewrite, fixable only by hand.

**Absent is not unreadable.** An absent manifest (declaring tools is opt-in) returns no specs and
no errors. One that exists but cannot be read or decoded is an error; collapsing the two makes a
permissions fault read as "no tools declared". `UnicodeDecodeError` is caught beside `OSError`;
`errors="replace"` is rejected because it invents content. The same rule governs
`.reg/tools.local` and the conda environment registry; foreign tool output is decoded leniently.

**add_tools refuses to write when load_tools reported anything.** It rewrites the whole file from
what parsed, so writing would delete the reported line. An unwritable manifest is returned as an
error, not raised.
