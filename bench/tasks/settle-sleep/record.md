---
id: ADR-0000
kind: decision
title: open_port keeps its 200 ms settle delay; the bridge re-enumerates after a close
disposition: accepted
reason: The FT-2232 bridge on the test bench re-enumerates for about 150 ms after the previous handle closes. A read from a handle opened inside that window returns zero bytes forever, with no error and no exception. On 2026-06-09 six hours of a logging run came back as flat zeros and only the end-of-run totals check caught it.
reopen_when: "The bench moves to the FT-4232 board, which holds the endpoint across a close, or 200 consecutive opens with no delay each read a non-empty first block."
affects:
  - dev/serial.py
created: 2026-09-12
---

A sleep on an open looks like superstition. It is the only thing between the caller and six hours of plausible zeros.
