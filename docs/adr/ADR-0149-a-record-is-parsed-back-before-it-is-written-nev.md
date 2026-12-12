---
id: ADR-0149
kind: decision
title: A record is parsed back before it is written, never quoted by rule
disposition: accepted
reopen_when: A renderer reaches disk without a round-trip.
check: grep -nE 'frontmatter\.(render|dump)\(' reglib/store.py reglib/tools.py
affects:
  - reglib/frontmatter.py
  - reglib/store.py
  - reglib/tools.py
  - tests/test_reg_records.sh
  - .reg/config
created: 2026-08-31
updated: 2026-11-22
---

`_quote_if_needed` decided quoting from a list of hazards -- a leading sigil, a `: `, a ` #`, a
leading quote. The list was incomplete: a value **ending** in a quote was emitted bare and
`_unquote` refused it; a value containing a newline broke the header too.

**The consequence is a stolen number.** A record that does not parse does not load;
`Store.next_number` is the max over loaded records plus one, so the next `reg new` reuses the
number and two files claim one id, which breaks what makes a bare `@reg 0008` marker unambiguous.
`reg lint` cannot report the collision: the broken half is not in the store.

**The rule: render, parse back, compare, then open a file.** `frontmatter.dump_checked` checks the
finished artifact once instead of a clause per hazard, and fails closed. `Store.write` (the sole
record writer), `Config.dump` (`.reg/config`) and
`tools._render_meta` (the capture sidecar) all go through it.

**The number is still allocated first, with no transaction.** `next_number` is derived from disk,
so a refused write leaves the count unchanged, and `id` must exist before there is anything to
validate.

The body is not checked: parsing depends only on the header, and comparing body bytes would
refuse records over line endings.

`tests/test_reg_records.sh` asserts the refusal and that no file and no reusable number are left
behind. The second half needs the file **count**: "next record is still `ADR-0001`" passes on the
broken tree too.
