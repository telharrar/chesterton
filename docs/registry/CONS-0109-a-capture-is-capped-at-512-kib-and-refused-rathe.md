---
id: CONS-0109
kind: constant
title: A capture is capped at 512 KiB and refused rather than truncated
disposition: accepted
value: 524288 bytes (512 * 1024), CAPTURE_MAX_BYTES in reglib/tools.py
reason: A silently short capture looks complete and makes every flag past the cut report as invented
reopen_when: A tool a repository needs prints more than 512K of help and cannot be split by subcommand.
affects:
  - reglib/tools.py
  - tests/test_reg_tools.sh
created: 2026-08-30
updated: 2026-11-22
---

A cap, not a truncation, and the distinction is the whole point. `curl --help all` and
`ffmpeg -h full` run to tens of thousands of lines. Keeping the first 512K would produce a capture
that *looks* complete -- a directory, a `.txt`, a `meta` -- and make `tool flags` report a false
miss for every flag documented past the cut. Nothing downstream can tell a short capture from a
short help. So the capture is refused loudly, with a pointer at per-subcommand capture, which gets
the same coverage in pieces small enough to hold.

512K is sized to refuse the pathological case, not to be reached in the ordinary one: in the tree
it was measured on, the largest capture is `tar` at 16663 bytes and all 21 files total 228K. A cap
that fires routinely would just be a smaller truncation.

Load-bearing with it: nothing is written until every target has been read and measured. Bailing
part-way would leave a directory with some files and no meta, the half-capture the `meta`-as-marker
rule exists to make detectable.

No `check`: only a capture attempt reveals a tool whose help outgrows 512 KiB, and
`reg tool capture <name>` reports the too-large cause by name when it happens.
