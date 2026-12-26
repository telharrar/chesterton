---
id: ADR-0593
kind: decision
title: The open-items pane is part of the reg-hover mod, and says why when it lists nothing
disposition: accepted
reason: The mod already loads every record, reloads when one changes, and is set up by reg setup claude --mod, so the pane reaches everyone who has it with an upgrade. An empty list is only good news when the records were read, so a failed load, an unreadable record file and a repository without a registry each get their own words.
reopen_when: Someone needs the pane without the hover cards, or the pane shows nothing open over records that were not read.
affects:
  - integrations/claude/reg-hover/**
symbols:
  - reg.py::_note_unreadable
created: 2026-12-26
updated: 2026-12-26
---

The pane (`/registry`) lists what `reg query --json` calls open. It reads; `reg set` stays the way to change a record.

Rejected: a mod of its own (the same loading code twice, and `reg setup` links one mod, ADR-0516); a private dashboard outside this repository (reaches nobody else).

`reg query` dropped a record file it could not parse without a word, so the pane could not have known. It now names each on stderr, with the exit code and the JSON unchanged; `unreadableCount` in cards.ts reads the count off that line.

The engine sets two limits on the code: an atom is accepted only in the file that makes it, so each file declares the ones it uses with the same key, initial value and shape; and `session.start` may be hooked once.
