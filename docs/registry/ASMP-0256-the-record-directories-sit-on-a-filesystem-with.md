---
id: ASMP-0256
kind: assumption
title: The record directories sit on a filesystem with hard links
disposition: accepted
reason: "atomic_write_text's write-once path is os.link: the name is created and a collision refused in one syscall, so there is no check-then-write window. That exists only where hard links do, so a record directory on FAT, exFAT or some SMB/NFS exports fails every reg new with EPERM or ENOTSUP. No fallback, deliberately: O_EXCL plus a write is the non-atomic half this module exists to remove."
reopen_when: A `reg new` run fails with an OSError from os.link on a repository whose records live on a mount without hard links.
affects:
  - reglib/atomic.py
  - reglib/store.py
created: 2026-09-11
---

Where this holds today: every filesystem `reg` has been run on -- ext4, xfs, btrfs, a parallel
network filesystem, tmpfs, APFS -- has hard links. Where it does not: FAT and exFAT (removable
media), some SMB shares and NFS exports configured without link support, and a few FUSE
filesystems. A repository checked out onto one of those can read its registry -- `query`, `lint`,
`show` and the hook only open files -- but cannot `reg new` or `reg init` a record.

The failure is loud, not silent: `os.link` raises, `Store.write` does not catch it, and the
traceback names `atomic.py`. That is the accepted shape. A fallback to `O_EXCL` plus a write
would make the tool work everywhere and lose the guarantee everywhere -- an interrupted write
would leave a half-record that parses as a record, which is the failure the module's docstring
recounts (the config file truncated to one comment line).

Anchored to `store.py` as well as `atomic.py` because `Store.write` is the caller that decides
`overwrite=False`; a future write path added there inherits the requirement.

To probe a mount before checking out onto it -- by hand, because it writes and a `check:` may not: `cd docs/registry && : > .ln.a && ln .ln.a .ln.b && echo ok; rm -f .ln.a .ln.b`.
