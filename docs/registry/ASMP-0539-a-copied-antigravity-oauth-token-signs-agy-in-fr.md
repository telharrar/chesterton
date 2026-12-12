---
id: ASMP-0539
kind: assumption
title: A copied antigravity-oauth-token signs agy in from a fresh HOME
disposition: accepted
reason: The agy-hydrogen smoke run (2026-11-23, 0.15.3) signed in from a fresh HOME with the copied token in all 10 cells; every stderr.log was empty.
reopen_when: An agy cell's stderr.log shows a sign-in failure, or agy starts keeping its login outside ~/.gemini/antigravity-cli.
affects:
  - reglib/harness/agy.py
created: 2026-11-23
updated: 2026-12-12
---

A fresh HOME was checked (2026-11-23) to start agy signed out with none of the local config. The copied token was first tried in the smoke run's first cell. GEMINI_API_KEY is the fallback if it fails.
