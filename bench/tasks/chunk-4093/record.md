---
id: ADR-0000
kind: decision
title: Chunks are 4093 bytes; the sink adds a 3-byte header and drops frames over 4096
disposition: accepted
reason: The frame sink prepends a 3-byte header to every chunk and discards, with no error and no counter, any frame larger than 4096 bytes. On 2026-07-14 a 4096-byte read made every full frame 4099 bytes; the sink dropped all of them and only the short final read arrived, so a 40 MB capture landed as 1.9 KB.
reopen_when: "The sink raises its frame ceiling (its status page reports max_frame above 4096), or the header moves out of band under the 2.x protocol."
affects:
  - io/chunks.py
created: 2026-09-12
---

4093 is 4096 minus the header the sink adds. Nothing in this file mentions the header.
