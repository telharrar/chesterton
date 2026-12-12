---
id: FLBK-0540
kind: fallback
title: The bench strip leaves an instruction-config file it cannot parse as it is
disposition: accepted
reason: An unparsable .claude/settings.json or .agents/hooks.json is refused by the agent that reads it too, so it wires no hook into the control; rewriting it would be repairing the user's file inside a cell. Left as it is, it delivers nothing in every condition alike, and its count is simply absent from strip.json.
reopen_when: An agent is found reading a settings or hooks file that Python's json module refuses (JSON with comments, trailing commas), so a hook it names reaches bare unstripped.
affects:
  - reglib/bench.py
symbols:
  - reglib/bench.py::strip_instructions
  - reglib/bench.py::_strip_agy_hooks
created: 2026-11-23
updated: 2026-12-12
---

**Unknown becomes:** a file left as it is, with no count in strip.json.

**Blast radius:** none for the comparison. The agent refuses the same file, so no hook reaches any condition through it.
