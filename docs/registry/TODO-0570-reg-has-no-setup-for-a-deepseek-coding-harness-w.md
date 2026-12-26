---
id: TODO-0570
kind: deferred
title: reg has no setup for a DeepSeek coding harness; which tool runs DeepSeek decides what it needs
disposition: open
area: product
affects:
  - reglib/setup.py
created: 2026-12-12
updated: 2026-12-26
---

reg reaches Claude Code, Codex, Antigravity CLI, Hermes Agent, pi and MiniMax Code (ADR-0504, ADR-0564 to ADR-0567). DeepSeek is a model, so the first step is naming the harness it runs in.

If it runs inside one of those, through a model setting or a provider entry, nothing is needed: that harness's hook or plugin already delivers the records. If it is its own coding CLI, look for the two places every integration so far has used: a point before the model's call where text can be added, and a point after a file edit where the result can carry text. Then add reg setup <name>, a reg doctor check and a suite, as ADR-0566 did for pi.
