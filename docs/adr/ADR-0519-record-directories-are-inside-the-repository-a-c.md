---
id: ADR-0519
kind: decision
title: Record directories are inside the repository; a config naming one outside it is refused
disposition: accepted
reason: "reg new writes into the record directories and renumber --rewrite edits files there, so a committed record_dirs: [../x] or an absolute adr_dir had them change files outside the checkout, and lint read those records as clean. Refused when the config is read, as a value reg cannot honour (ADR-0347)."
reopen_when: A repository needs its records in a directory outside its own tree, such as a shared registry checked out beside it.
affects:
  - reglib/store.py
created: 2026-11-10
updated: 2026-12-15
---

- **Alternatives:**
  1. Allow it. A shared registry outside the tree would work, but `reg new` and `renumber --rewrite` would write outside the checkout, and lint would pass records that no commit of this repository holds.
  2. Allow it with a note. A note is easy to miss, and the writes would still happen.
  3. Refuse it only when writing. Then reads would return records that the next write refuses.
  4. Refuse it when the config is read (chosen).
- **Why this one:** a value reg cannot honour is refused where it is read (ADR-0347), so every command fails the same way, with the key and the value named, before anything is written.
- **What it costs:**
  - A shared registry checked out beside several repositories is not supported. Each repository holds its own records.
  - The check is lexical: an absolute path, or one that starts by climbing to the parent directory. A symlinked directory inside the tree that points outside it is not caught.

Since 2026-12-15 the path is also resolved, so a committed symlink that leads outside is refused the same way (TODO-0584).
