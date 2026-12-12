---
id: ADR-0000
kind: decision
title: APP_HOME is consulted before HOME; HOME on the build hosts is shared and read-only
disposition: accepted
reason: Every service account on the build hosts shares one HOME, /home/shared, mounted read-only on every worker. APP_HOME is the per-job writable directory the job runner sets. On 2026-06-21 a HOME-first build pointed thirty concurrent jobs at one state file: twenty-eight died on EROFS and two raced and corrupted it.
reopen_when: "The job runner stops setting APP_HOME (a running job shows it unset), or HOME is mounted per-job and writable on every worker."
affects:
  - paths/home.py
created: 2026-09-12
---

Preferring a private variable over HOME looks like not-invented-here. On these hosts HOME is the one path that cannot be written.
