---
id: ASMP-0307
kind: assumption
title: Record headers are assumed to come from reg's own encoder; hand-edited ones are never checked
disposition: accepted
reason: "The encoder guarantees the WRITE path: everything reg emits is YAML-readable, and dump_checked parses it back before it lands (ADR-0149, ADR-0306). Nothing guarantees the READ path. Records are hand-editable Markdown and this parser is deliberately laxer than YAML, so a header reg never wrote can lint clean and still be refused outright by a real parser."
reopen_when: Hand-edited headers turn up in practice rather than only in a test, or some consumer starts reading records without going through this parser -- at which point the divergence stops being theoretical and validating on read becomes worth the cost of a gate that can only refuse.
affects:
  - reglib/frontmatter.py
  - reglib/lint.py
created: 2026-09-17
updated: 2026-11-22
---

What is assumed: that a record header was produced by this encoder. True for every header reg
writes, false once a file is edited by hand -- a first-class use, since records are plain Markdown
in git.

Measured twice: a hand-written header

    title: - a hand edited list-looking title

gives "1 record(s), no findings", exit 0, and shows and queries normally, while PyYAML 6.0.3
refuses it with a ScannerError.

The guarantee is one-directional. ADR-0149 parses every rendered header back before it reaches
disk, and ADR-0306 quotes what reg writes so an outside parser reads it too; both act at write
time. The read side of `reglib/frontmatter.py` is deliberately laxer than YAML: it refuses a listed
set of hazards -- a leading flow indicator, a comment sigil, a nested-mapping colon -- and reads
anything else as a string. On read there is no round trip to back that list up: the file is the
input.

Rejected: validating YAML conformance on read in `reglib/lint.py`. Lint is the blocking pre-commit
gate. The encoder can fix a hazard by quoting; a linter can only refuse the commit, on records reg
reads fine, and a gate that refuses work it cannot repair teaches people to bypass it.

Scope: the header only. Nothing degrades -- reg reads and reports such a file correctly by its own
rules. The assumption is about who wrote the file, hence not a fallback.
