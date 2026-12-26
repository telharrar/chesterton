---
id: CONS-0591
kind: constant
title: Verification retains at most 16 KiB of raw output per running check
disposition: accepted
value: 16384 bytes
reason: Five lines alone cannot bound memory for a single long line. A 16 KiB window leaves about 3 KiB per diagnostic line while bounding retained bytes for each concurrent check. Apply it before decoding on both completion and timeout.
reopen_when: A real failure loses the evidence needed to diagnose it at this limit, or verifier memory grows with the total number of bytes emitted by one check.
affects:
  - reglib/verify.py
  - tests/test_reg_verify.sh
created: 2026-12-26
---

The verifier drains the combined stream throughout execution, then decodes the trailing window and displays up to five lines. A split character at the start of the window can produce a replacement character. The limit covers raw output, excluding metadata and the decoded representation.
