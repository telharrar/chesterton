---
id: FLBK-0546
kind: fallback
title: The api loop's Grep skips a file it cannot read as UTF-8 text, as grep skips binary files
disposition: accepted
reason: A search over a repository meets images, archives and bytecode; one unreadable file failing the whole Grep would leave the model with no result at all. Skipping it is what grep and Claude Code's Grep do with binary files, so the tool behaves as the model expects on every harness.
reopen_when: A task's governing text lives in a file that is not UTF-8, so the api loop's Grep cannot find what the other harnesses' searches find.
affects:
  - reglib/harness/api_loop.py
symbols:
  - reglib/harness/api_loop.py::Loop
created: 2026-11-23
updated: 2026-12-12
---

**Unknown becomes:** a file left out of Grep's results.

**Blast radius:** a text file in another encoding is invisible to the api loop's Grep. The model can still open it with Read.
