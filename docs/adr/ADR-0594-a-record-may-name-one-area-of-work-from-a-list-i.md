---
id: ADR-0594
kind: decision
title: A record may name one area of work, from a list its repository defines
disposition: accepted
area: product
reason: The question is how the open work is spread over licensing, product, infrastructure and so on, which neither the kind nor the anchored path answers. A free name would drift into near-duplicates, so a repository lists its names and reg refuses any other. Without a list nothing changes, so an upgrade adds no warning.
reopen_when: Records regularly need two areas, or open records keep the wrong area because nobody corrects the one given when they were written.
check: bash tests/check-suite.sh tests/test_reg_area.sh
affects:
  - reglib/store.py
  - reglib/lint.py
  - reglib/record.py
  - reg.py
  - .reg/config
  - tests/test_reg_area.sh
  - integrations/claude/reg-hover/**
created: 2026-12-26
---

`areas:` in `.reg/config` lists the names; `area:` on a record is one of them, written by `reg new --area` and `reg set --area`.

| the repository | an open record without an area | a name off the list |
|---|---|---|
| lists areas | warning (`missing-area`) | refused when written, error in lint (`unknown-area`) |
| lists none | nothing said | `--area` refused, naming the key |

A closed record may have an area and is held to the list, but owes none. Neither does an import nobody has triaged. `reg query --area none` lists the records without one, so `none` cannot be an area.

**One per record**, so the counts add up to the number of open records. The `/registry` pane filters by it with a dropdown whose options carry the counts.

**The hook does not deliver it.** What the work is does not help someone editing the file, and it would spend the budget the reasons need.

Rejected: deriving the area from `affects` by path rules (a licence decision is anchored to the code that imports the dependency, so the path names the wrong area); free-form tags (names drift apart, and several per record no longer add up); making a missing area an error (an agent would guess one to get its commit through, and a guessed area is worse than none).
