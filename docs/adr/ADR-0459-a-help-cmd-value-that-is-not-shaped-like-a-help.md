---
id: ADR-0459
kind: decision
title: A help_cmd value that is not shaped like a help spelling is refused, at read and at write
disposition: accepted
reason: help_cmd was inserted before note, so an older manifest's note now sits in column 6, and reading it as a spelling would RUN it and file the output as the tool's contract. A value must be an argv fragment whose first word is dash-led or the literal help.
reopen_when: is_valid_help_cmd accepts a value whose first word is neither dash-led nor help, or a manifest note in column 6 is run as a help command.
affects:
  - reglib/tools.py
  - reg.py
symbols:
  - reglib/tools.py::is_valid_help_cmd
created: 2026-09-27
updated: 2026-11-22
---

`help_cmd` was inserted BEFORE `note`, so a manifest that already carried a note now has it in the
help_cmd column. Reading it as a help spelling would not merely mis-file a string, it would run it,
capturing the tool under a command nobody wrote. So a value not shaped like a help spelling is
refused loudly, on the channel every other malformed line uses, and the error tells the operator to
insert a `-` before the note. It is refused at read and at write for the reason ADR-0457 gives for
names. Why the column exists, and why it replaces the default spellings, is ADR-0467.

**The shape.** An argv fragment (split with `shlex`, as capture splits it) whose FIRST word is
dash-led (`--help all`, `-h full`) or the literal `help` (`help`, `help all`, `help -a`), and every
word an option or a bare command word. Prose fails on the punctuation it cannot help carrying:
`no version; flags stable` dies on `version;`. An unbalanced quote is refused, since nothing could
run it.

**The first-word anchor closes a one-word hole.** The rule was once "dash-led OR a single word",
which accepted a one-word note: `dssp<TAB>...<TAB>vendored` loaded with no error, rendered as a
declared spelling, and the next unrelated `tool add` made it permanent.

Refused deliberately: `-?` and `/?` (Windows) and `help:help` (Maven). No declared tool uses them,
and a value this rejects names itself rather than mis-capturing.
