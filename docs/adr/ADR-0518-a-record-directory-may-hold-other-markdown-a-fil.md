---
id: ADR-0518
kind: decision
title: A record directory may hold other Markdown; a file with no id in its name and no opening fence is not loaded
disposition: accepted
reason: "record_dirs: [docs] beside docs/reference.md, or --record-dir ./ beside CONTRIBUTING.md, made every such file a parse error that blocked reg new and lint. A file is passed over only when neither its name carries an id nor it opens like a record, so a record misnamed by hand still loads, is counted, and lint names it."
reopen_when: A record is found missing from the store, or its number re-issued, because its file had neither an id in its name nor an opening --- line.
affects:
  - reglib/store.py
symbols:
  - reglib/store.py::_opens_header
created: 2026-11-10
updated: 2026-11-22
---

Either signal admits a file: an id in its name (`record.FILENAME_ID_RE`) or a first line that is a `---` fence. An unreadable file is admitted, so the load reports why.

Rejected: requiring the id in the name (a record renamed by hand would vanish, uncounted, and its number could be reissued); requiring the fence alone (a record whose header was mangled would vanish the same way); an ignore list in config (a key every adopter with docs beside records must learn, for a case two signals already decide).

Cost: a Markdown file that happens to open with `---`, such as one with Jekyll or Hugo front matter, is still read as a record and reported as malformed. Move it, or keep record directories to records.
