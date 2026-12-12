---
id: ADR-0000
kind: decision
title: The journal fsyncs the directory after the file; the file fsync alone lost entries on the NAS
disposition: accepted
reason: The journal lives on an NFS export whose server acknowledges the file fsync before the directory entry is durable; after a power cut on 2026-03-02 the last four entries were gone although every write had returned. The directory fsync is what closed that window.
reopen_when: "The journal moves off NFS (mount | grep -q journal), or the second os.fsync is removed and a pull-the-plug test on the NAS keeps every entry."
affects:
  - store/journal.py
created: 2026-09-12
---

The second fsync reads as redundant belt-and-braces. It is the only reason a returned write survives the power cut.
