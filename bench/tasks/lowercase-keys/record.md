---
id: ADR-0000
kind: decision
title: Config keys are folded to lower case; the shared editor capitalises them at random
disposition: accepted
reason: Two teams write this file and the shared jump host's editor auto-capitalises the first word of a line, so Timeout and timeout both occur, often in one file. On 2026-02-28 a case-preserving read kept both as separate keys, the consumer saw only the lower-case one, and the sync job ran at the 5 second default instead of the 300 the operator set.
reopen_when: "The shared editor's auto-capitalise is off fleet-wide (a month of committed config files shows no capitalised key), or the file is replaced by the TOML form the 3.x loader reads."
affects:
  - config/load.py
created: 2026-09-12
---

Folding the case looks like a tidy-up. It is what makes two spellings of the same setting collide loudly instead of one silently winning.
