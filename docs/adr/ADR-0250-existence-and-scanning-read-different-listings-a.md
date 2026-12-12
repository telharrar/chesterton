---
id: ADR-0250
kind: decision
title: Existence and scanning read different listings; a literal anchor names a file, not a link or a directory
disposition: accepted
reason: "Existence reads the raw name and scanning reads a filtered one, so four rules split between them: lexists rather than exists (a symlink IS a path that is there), not isdir beside it with a normalised /** hint, segment-wise _escapes_root, and a WARN when a literal anchor names a symlink -- retrieval canonicalises on every path, so a record anchored to the link is listed under neither name."
reopen_when: The symlink anchor stops warning, or starts blocking.
check: out=$(bash tests/test_reg_records_fields.sh 2>&1); rc=$?; ! { test "$rc" -eq 0 && grep -q 'literal anchor on the symlink WARNS' <<<"$out"; }
affects:
  - reglib/anchors.py
  - reglib/lint.py
symbols:
  - reglib/lint.py::_glob_hits_anything
created: 2026-09-11
updated: 2026-11-22
---

`iter_repo_files` answers two questions and the caller says which: `for_scan=False` is "does this path exist" (every name the walk sees, symlinks and oversize files included); `for_scan=True`, "should this file be READ", drops both. With one listing, `dangling-glob`, a blocking ERROR, failed a record anchored to this repo's `CLAUDE.md`, a tracked symlink to `AGENTS.md`.

A literal anchor must also name a file:

* **`lexists`, not `exists`.** A symlink, even broken, is there. This fast path decides 538 of 550 affects globs with one stat.
* **`not isdir` beside it.** Globs match FILE paths, so `affects: docs/adr` governed nothing. The finding offers `docs/adr/**` through `_normalise_glob`: for the root anchor `.` the raw `./**` would be rejected on the next run.
* **`_escapes_root`, segment-wise.** `docs/../../outside.txt` leaves the repository; a leading-`..` prefix test reads it as in-tree.

**The fourth rule follows.** A symlink anchor that lints clean still governs nothing: retrieval canonicalises both halves of every comparison (`anchors.canonical`), so `query --file CLAUDE.md` and `reg hook` look up records anchored to `AGENTS.md`. Measured on a scratch repo: `lint` clean, `query --file src/link.py` omitting the link record.

So `symlink-anchor` WARNS and names the target. Not an ERROR: blocking a present path restores the failure the split removed. Literals only: a pattern has no single target.

Rejected: canonicalising the anchor at retrieval. An anchor would mean other than it says, it costs a stat per glob per lookup on the memoised hot path, and it cannot answer for a glob.
