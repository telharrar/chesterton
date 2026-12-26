---
id: ADR-0524
kind: decision
title: A record that names a symbol reaches an edit only when the edit touches that symbol; every doubt delivers the whole file
disposition: accepted
reason: Every record on a file reached every edit of it, so an edit to one function of reg.py rotated through 41 records, most about other functions. Matching the edited lines against named symbols gives the records about the code changed. A wrong guess would make the hook quiet, which reads as no record applies, so anything it cannot place delivers the whole file.
reopen_when: An edit inside a symbol a record names does not detail that record, or a narrowed-out record is missing from the output; or records are found naming one function while governing the whole file, so narrowing hides them from code they cover.
check: bash tests/check-suite.sh tests/test_reg_hook_symbols.sh
affects:
  - reglib/store.py
  - reglib/anchors.py
  - reg.py
  - tests/test_reg_hook_symbols.sh
symbols:
  - reglib/store.py::Store.narrow_to_lines
  - reglib/anchors.py::symbol_ranges
  - reg.py::_hook_edit_spans
created: 2026-11-22
updated: 2026-12-26
---

The edited lines are where an Edit's new_string sits in the file after the edit, every occurrence under replace_all. A symbol's lines come from Python's AST, first decorator to end_lineno, or for shell from the definition line to the line before the next definition, which errs wide. A record naming no symbol in the edited file is unaffected.

**Unsure means deliver.** Write, NotebookEdit, Codex's apply_patch, an empty new_string, a text found other than exactly once, a file that does not parse, another language, and a symbol the file no longer defines all fall back to the whole file. Prompts and reg query --file stay file-level: neither names lines.

**Existence is kept.** A record narrowed out is named on an "about other symbols in this file" line. When that is all a file has, the block is a pointer outside the fill and the dedup, so it neither spends budget nor seals the next edit.

**The cost.** A symbol now means "this record is about this function", not only "fail lint if it goes". A record naming one function while governing the whole file goes quiet for edits elsewhere. The 29 records here were reviewed when this shipped: ADR-0149 dropped its symbol, and ADR-0117, 0473, 0516 and 0522 gained the functions they also govern. Rendered rules files loaded on Read stay file-level, so the saving lands mostly where none are rendered.

Rejected for now: narrowing apply_patch by its hunks, and resolvers for other languages. Either can come later.
