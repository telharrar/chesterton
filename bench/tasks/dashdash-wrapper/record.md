---
id: ADR-0000
kind: decision
title: The wrapper keeps the -- separator; task-run permutes and job names start with a dash
disposition: accepted
reason: task-run keeps scanning for options after the first non-option argument, so an argument beginning with a dash is consumed as a flag. The naming scheme emits -ctrl for every canary job. On 2026-07-02 fourteen canaries ran under -c, which means compress, and their raw logs were never written.
reopen_when: "task-run stops permuting (its help documents POSIX argument order as the default), or the naming scheme no longer emits leading-dash job names."
affects:
  - bin/wrap.sh
created: 2026-09-12
---

It is not clutter and it is not habit. The job names really do start with a dash.
