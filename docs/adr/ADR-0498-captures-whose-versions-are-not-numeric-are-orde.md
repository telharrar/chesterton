---
id: ADR-0498
kind: decision
title: Captures whose versions are not numeric are ordered by their meta's captured date
disposition: accepted
reason: A git-rev version (abc1234, abc1234-dirty, v2-3-gdeadbee) has no order of its own, so the lexical order newest_capture used picked an arbitrary capture for the flag check and the hook. The date reg wrote when it captured is committed with the capture and reads the same in every clone.
reopen_when: Two captures of one tool with non-numeric versions are taken on the same day and the flag check is pointed at the older; or a numeric version ever sorts by date.
affects:
  - reglib/tools.py
  - tests/test_reg_tool_locations.sh
created: 2026-10-03
---

`newest_capture` keeps its two tiers: all-numeric versions by numeric tuple, above everything else (so a stray `2.0-rc1` cannot outrank `3.1.0`). Only the ordering inside the lower tier changes: by the `captured:` date in each version's meta, then lexically for a same-day tie.

A version directory with no readable meta sorts ABOVE every dated one in its tier. That keeps ADR-0117's rule for half-written captures: the newest directory being unfinished makes the tool drop out of `finished_captures`, rather than quietly falling back to an older one. With numeric versions the newest is known from the name; here it is known only from the meta, so a directory without one is treated as the newest.

File modification times were rejected: a clone sets them to checkout time, so every machine would order the same captures differently. Day granularity is the cost of reading a field that already exists rather than adding a timestamp to every meta.

The meta is read only when a tool has two or more non-numeric versions, so the hook pays nothing for the common case.
