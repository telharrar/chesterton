---
id: FLBK-0304
kind: fallback
title: allocation runs unlocked where fcntl is unavailable
disposition: accepted
reason: store.allocation_lock returns a no-op when `import fcntl` fails (Windows), when the repository root cannot be opened, or when flock itself raises -- so reg new keeps allocating single-process rather than dying. Failing closed would break the command outright to protect against a race the caller may not be running.
reopen_when: Windows becomes a supported platform, or a collision is observed on a platform where fcntl imported fine -- which would mean flock did not exclude, an NFS or SMB export being the case to look at.
check: "stat -f -c %T . | grep -qE 'nfs|smb|cifs'"
affects:
  - reglib/store.py
  - reg.py
created: 2026-09-17
updated: 2026-11-22
---

What it hides: nothing that was previously reported. Without a lock the allocation is what it was
before the lock existed, `max(on disk) + 1` from a snapshot, so the degradation is a return to the
prior behaviour, not a new failure mode.

Blast radius: two concurrent allocations can claim one number, which lint reports as
`duplicate-id` and `reg renumber --collisions` repairs. That is visible and repairable; a hard
refusal to allocate would not be.

The three branches are not equally likely. The lock is the repository root, which every
repository reg allocates in has, so the cannot-open branch is close to unreachable. It stays a
no-op rather than an error because a root that cannot be opened is a failure the command reports
better on its own terms.

The flock branch is the one that can still fire on a working machine: ENOLCK on an export with no
lock daemon, or EINTR on a signal Python did not retry. Letting it out would be worse than the
unlocked allocation: nothing in the top-level handler catches OSError, so it would surface as a
traceback and leak the descriptor.
