---
id: ADR-0456
kind: decision
title: reg lint blocks on the tool manifest only when it cannot be parsed
disposition: accepted
reason: pin was the only thing that made the manifest block a commit, and no manifest in use pinned anything. A parse error is a structural fault with one reading, so it still blocks; nothing about the machine ever does.
reopen_when: A tool rule other than parse-error is added to reg lint, or a consumer needs a commit-time tool contract.
supersedes:
  - ADR-0104
  - ADR-0105
affects:
  - reglib/lint.py
  - reglib/tools.py
  - reglib/doctor.py
created: 2026-09-27
updated: 2026-12-12
---

Replaces ADR-0104, whose split between declaration faults and machine state existed to keep `pin` from blocking on a laptop fault. With `pin` gone the split has nothing left to divide.

The policy column is kept in `.reg/tools` and read by nothing, so existing manifests load unedited. `reg doctor` names a leftover `pin`.

It also supersedes ADR-0105, whose rule on when `pin` is safe has nothing left to govern once `pin` is gone.

## Column 2 is read again, 2026-10-03

The policy column this record kept "read by nothing" is now the location (ADR-0496). Its old values `any`, `pin` and `unversioned` mean PATH, so the manifests this record left loading still load. Nothing here changes: lint still blocks on the manifest only when it cannot be parsed, and a location value that is not one is exactly that.
