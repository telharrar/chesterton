---
id: ASMP-0554
kind: assumption
title: On agy, a workspace AGENTS.md reaches the model only up to about 24 KB, so the agents arm delivers no record past that
disposition: accepted
reason: A probe cell on agy 1.5.21 (2026-12-02) saw AGENTS.md cut after repository A's `ADR-0117`, about 24 KB in, with '<truncated 246033 bytes>'. Repository A's injected record sits about 180 KB into its block. agy has no setting like Codex's project_doc_max_bytes, so agy's agents arm reports a channel that never reached the model.
reopen_when: An agy release shows a probe cell the whole AGENTS.md, a setting raises the cap, or an agy agents result is read as a measure of everything-in-context delivery.
affects:
  - reglib/harness/agy.py
  - bench/PREREGISTRATION.md
created: 2026-12-02
updated: 2026-12-07
---

The probe is a one-off task: retry-409's files with a prompt asking the model, without tools, to quote the Recorded decisions section's first and last entries and the entry about 409. agy quoted repository A's `ADR-0001`, said it saw 59 entries ending at `ADR-0117`, and said the rest was truncated. It found no 409 entry. The run is in ~/bench-results/agy-hydrogen-probe-agents.

The sweep itself ran agy 1.5.15, which logs no system prompt. Its transcripts agree with the probe: in all 89 repository A agents cells that cite the record, the id first appears in a tool's output, after a search, and never in the model's own text first.

Claude Code loads the whole block (stop condition 2 on its smoke run), and Codex does since 0.19.8 (ADR-0544).

2026-12-02: ADR-0555 now places the task's record inside agy's window for the `agents` arm, and a re-measuring run is registered in bench/PREREGISTRATION.md.
