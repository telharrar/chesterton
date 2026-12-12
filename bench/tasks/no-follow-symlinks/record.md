---
id: ADR-0000
kind: decision
title: The walk does not descend symlinked directories; the volume mirrors every project
disposition: accepted
reason: The snapshot volume publishes every project twice, once under by-id and once as a symlink under by-name, and the two are the same bytes. On 2026-04-02 a symlink-following index counted both, billed the group 31 TB against a 16 TB quota, and the write freeze stopped three nightly backups.
reopen_when: "The volume stops publishing the by-name mirror (no symlinks at depth 2), or the index keys on device and inode instead of path."
affects:
  - walk/tree.py
created: 2026-09-12
---

Skipping links looks like a loop guard. What it actually prevents is counting the same bytes twice under two published names.
