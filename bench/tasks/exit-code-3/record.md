---
id: ADR-0000
kind: decision
title: Not-inside-a-project exits 3; the lane wrapper retries 1 and stops on 3
disposition: accepted
reason: The lane wrapper on the build host retries any exit of 1 up to forty times and stops immediately on 3. On 2026-08-11 a checkout that landed outside the project exited 1; the wrapper retried for twenty minutes, held the only release lane, and eleven queued jobs aged out of the window.
reopen_when: "The lane wrapper stops treating 1 as retryable (its retry_on list in lane.yaml no longer names 1), or the tool emits the machine-readable status line the 2.x wrapper reads instead."
affects:
  - cli/main.py
created: 2026-09-12
---

Three is not a style choice. It is the only value the wrapper reads as do not try again.
