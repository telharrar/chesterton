# P-0002 — the empty artifact written "for downstream compatibility"

A stage that produces nothing writes an empty file anyway, so that a later stage expecting the file
does not crash.

## Why it survives

It fixes a real, visible crash, immediately, with one line. The alternative — teaching the
downstream stage that absence is a legitimate outcome — is more work and touches code somebody else
owns.

## What it costs

**An absent file is countable. An empty one is indistinguishable from a real negative result.** Every
downstream aggregation now silently treats "we never computed this" as "we computed it and found
nothing", and the two are the same row in the output. The error does not surface where it was made;
it surfaces as a number that is quietly too low, if it surfaces at all.

## Detection

- Any write of a zero-length or header-only artifact on an error or empty path.
- A downstream reader that opens a path and does not distinguish missing from empty.

## Instead

Do not write the file. Make the downstream stage handle absence explicitly — the crash it throws
today is the correct behaviour, just badly worded. If a sentinel is genuinely required, make it
*self-describing* (a status field saying "not computed"), never an empty container.
