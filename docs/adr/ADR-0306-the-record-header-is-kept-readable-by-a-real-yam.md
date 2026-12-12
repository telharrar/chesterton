---
id: ADR-0306
kind: decision
title: the record header is kept readable by a real YAML parser, except for numbers and dates
disposition: accepted
reason: ADR-0149's round trip guarantees the write and is untouched; it guarantees self-consistency, which stops being the question once a second reader exists. The encoder now also quotes the YAML indicators and the null/bool plain scalars. Number- and date-shaped values stay bare in EVERY field, not only the created line -- a deliberate trade, not a claim they are harmless.
reopen_when: A record header is found that a mainstream YAML parser refuses or retypes, or reg gains a non-Python reader -- which would move conformance from a test expectation to something the writer must assert.
affects:
  - reglib/frontmatter.py
  - tests/test_reg_records.sh
  - tests/test_reg_records_fields.sh
created: 2026-09-17
updated: 2026-11-22
---

Measured with PyYAML 6.0.3: a title beginning "- " was emitted bare and lint was clean, while
PyYAML refused the file (ScannerError); "null", "~", "true", "yes" came back as None or a bool.
Once a second reader exists (yq, a GitHub Action, a docs site), reg agreeing with itself is not
enough.

**The cost.** The rule is field-blind, so leaving number- and date-shaped values bare applies to a
title too: "123" comes back as int 123, "1:30" as 90 (YAML 1.1 sexagesimal), "0x1F" as 31, ".inf"
as float inf. Rejected: quoting them, which would quote every `created:` line and destroy the one
reading an external consumer wants, to protect a title nobody has written as a bare number. The
suite asserts the exclusions.

reg and its suites import no YAML library, so conformance is pinned as expected renderings in
tests/test_reg_records_fields.sh, not asserted at write time.

Churn: re-rendering every live record with the old and new encoder gave 284 records, 0 different.
284 predates this record, so a lint count of 285 is the same measurement; reglib/frontmatter.py
and tests/test_reg_records.sh carry the same 284.

A value with a control character (C0 other than tab, CR, LF; DEL; C1; U+2028; U+2029) or
non-UTF-8 bytes is refused at write, and a bare `=` is quoted: reg's own parser read them back
unchanged, so the round trip passed headers PyYAML refuses.
