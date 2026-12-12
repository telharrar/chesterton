---
id: ADR-0150
kind: decision
title: A data contract keyed to filetype is the wrong axis for stage-based work
disposition: accepted
reason: The removal has to be findable by the next person who proposes rebuilding it
reopen_when: A data format in a repository using reg is read by three or more scripts across stages and its structure is stable across producer versions
supersedes:
  - ADR-0124
affects:
  - reg.py
created: 2026-08-31
updated: 2026-12-12
---

**What it was.** `reg schema` recorded a data file's structure --
format, separator, header mode, columns -- keyed to a `reads:` glob, so a misparse could not silently
produce a confident wrong number. Its checks (`columns`, `dtype`, `min-rows`, `unique`,
`monotonic`, `null-rate-max`) were roughly pandera's, bolted to files on disk. It was removed
once it was complete.

**Why it failed: the key was wrong.** A filetype key assumes structure belongs to the file. In
stage-based work it belongs to **a script at a stage**: the same `.tsv` means different things
before and after normalisation. It could not describe
reg's own `.reg/tools`, whose "trailing fields may be omitted" rule it had no way to express.

**The trap a rebuild hits first: inference cannot verify itself.** A schema inferred from a file
always passes against it -- green forever, checking nothing. The guards were: `infer` lands on an
open `assumed` disposition; promotion to `verified` must name a *different* file; inferred output
is a draft (it proposed `min-rows: 4011` from one sample). A per-stage rebuild inherits this.

**What to do instead.** Enforce at the stage boundary, at runtime, versioned with the code:
pandera, pydantic or plain asserts. When two stages agree on a
shape, record an `assumption` anchored to **both** scripts with a `reopen_when`; the hook shows
the producer's contract when the consumer is edited. One format meeting the falsifier justifies a
hand-written record, not the subsystem.
