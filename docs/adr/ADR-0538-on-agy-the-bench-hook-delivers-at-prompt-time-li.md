---
id: ADR-0538
kind: decision
title: On agy, the bench hook delivers at prompt time like Claude's, and after an edit one model turn late, through a relay
disposition: accepted
reason: agy's PostToolUse cannot add context, so reg hook cannot answer an edit there. Its PreInvocation can inject a system message. The relay delivers the prompt's records before the first turn, as Claude's UserPromptSubmit does, and queues each edited path for the next turn's injection, once each. A sweep on agy measures that delivery, not Claude's.
reopen_when: agy's PostToolUse gains a way to add context, a hooked cell delivers a record twice or not at all after an edit, or agy and Claude hook rows are compared as the same treatment.
affects:
  - reglib/harness/agy_relay.py
  - reglib/harness/agy.py
  - tests/test_reg_bench_harness.sh
created: 2026-11-23
updated: 2026-12-07
---

- **Alternatives:**
  1. No `hook` arms on agy. The harness would measure only the instruction channels, and the hook, the thing under test, would go unmeasured there.
  2. PreInvocation for the prompt's files only. That matches Claude's UserPromptSubmit, but a file the model opens or edits later would never deliver its records.
  3. A relay (chosen). PostToolUse queues each edited path, and the next PreInvocation asks `reg hook` about it and injects the answer, once each.
- **Why this one:** it is the closest agy can get to Claude's two deliveries without patching agy. The prompt's records arrive before the first turn, as on Claude, and an edit's records arrive one model step later rather than never. State in the cell's logs keeps a record from being delivered twice.
- **What it costs:**
  - After an edit, the model has already chosen its next action before the records arrive, so a violation in that step cannot be prevented.
  - A tool agy names outside the `edit|write|create|replace` pattern is not queued.
  - agy and Claude `hook` rows measure different deliveries and are compared descriptively only.

2026-12-02: agy's `none` sweep on repository A passed (`bare` 8 of 75, `hook` 0 of 75), with the delivery this record describes.
