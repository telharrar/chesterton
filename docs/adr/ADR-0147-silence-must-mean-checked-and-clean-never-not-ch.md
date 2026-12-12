---
id: ADR-0147
kind: decision
title: Silence must mean checked and clean, never merely not checked
disposition: accepted
reopen_when: A not-checked channel is folded into a success count or into silence, or -q stops suppressing the two not-checked channels identically.
check: "! (grep -q 'had no capture to check against' reg.py && grep -q 'nothing captured, so were not checked' reg.py)"
affects:
  - reg.py
  - reglib/tools.py
created: 2026-08-31
updated: 2026-12-12
---

A pass that reports nothing about input it never examined looks like a clean result. Each
time, the fix was **a distinct channel that is counted and printed**, folded into neither the
success count nor the silence.

**Two remain**, both printed by `_render_tool_findings_text`, the renderer `reg tool flags` and
`reg scan` share. They are split by what is missing, and both are fixed by capturing:

* `had no capture to check against`: the capture does not reach the invocation seen. Capture the
  help that governs it, with `--sub` when a subcommand is missing.
* `nothing captured, so were not checked`: no capture at all. Run `reg tool capture <name>`.

The removed format-contract subsystem showed why counts stay separate:
`2 violation(s), 1 unreadable, 1 unrunnable` names three fixes where `4 findings` names none.

**The cost.** Each channel is another line on a healthy run, and output nobody reads is its own
failure. So `-q` suppresses them, *identically*: two channels disagreeing about `-q` teaches a
caller to distrust both. A future channel describing *the store* would stay loud under `-q`,
which silences the local machine's limits, not the record set.

The check greps for the channels' own lines, so it reopens when one stops being printed, not when
a function is renamed.

Rejected, if not-checked output ever drowns the report: dropping it. Narrow what is *considered*
instead, as the scan passes do with a path scope.
