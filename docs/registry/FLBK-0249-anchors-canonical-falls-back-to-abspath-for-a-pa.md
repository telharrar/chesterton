---
id: FLBK-0249
kind: fallback
title: anchors.canonical falls back to abspath for a path the kernel cannot name
disposition: accepted
reason: "realpath calls lstat, so it raises where abspath (pure string arithmetic) could not: ValueError on an embedded NUL, UnicodeEncodeError on a lone surrogate. Both arrive in reg hook payloads, which are JSON rather than argv, and the raise escapes to cmd_hook outer handler, which returns silently -- so no record block is built at all, for any path in the payload, including the good ones."
reopen_when: anchors.canonical is simplified to a bare os.path.realpath.
check: out=$(bash tests/test_reg_tools_scan.sh 2>&1); rc=$?; ! { test "$rc" -eq 0 && grep -q 'path it cannot open' <<<"$out"; }
affects:
  - reglib/anchors.py
  - reg.py
symbols:
  - reglib/anchors.py::canonical
created: 2026-09-11
updated: 2026-10-05
---

A path the kernel will not accept has no physical form to resolve to, so the textual normalisation is the whole of the right answer for it. It is not a repair: the path still fails, later and per file, in the hook tools loop that opens it -- where one bad name costs one file rather than the whole response. Swapping the eight abspath call sites to canonical (ADR-0234 root resolution, and the hook path bucketing) is what made this reachable; before it, no caller of a caller-supplied path ever stat-ed the name.
