---
id: ADR-0470
kind: decision
title: "Only the word off switches the tool subsystem off; any other tools: value reads as auto"
disposition: accepted
reason: "Switching a subsystem off is the answer a typo must never produce by accident: a misspelt off keeps the subsystem running, where it is visible, rather than silently skipping the manifest's lint check. A deliberate exception to ADR-0347's refuse-what-cannot-be-read rule, and the mirror of verify, where only the exact word enabled turns the runner on."
reopen_when: "A tools: value other than off (case and surrounding space aside) switches the subsystem off, or an unrecognised tools: value is refused or noted instead of read as auto."
affects:
  - reglib/store.py
symbols:
  - reglib/store.py::Config
created: 2026-09-27
updated: 2026-09-27
---

Moved here from the comment on `Config.tools_mode` in `reglib/store.py` on 2026-09-27.

`Config` reads `tools` as `off` only when the stripped, lower-cased value is exactly `off`. Everything else -- `auto`, an empty value, a typo -- is `auto`. `allocate_from` and `verify` note an unknown value; `tools` does not, because the failure it guards against is the quiet one: a misspelt `off` that disabled the subsystem would drop the manifest's parse-error check from `reg lint` with nothing on screen, while a misspelt `off` that leaves it running is visible in every `reg tool` command and in `reg doctor`.

## Split out of ADR-0270 (2026-09-27)

This fact was one paragraph of ADR-0270 ("Only `off` is read ..."), which now points here. It is a partial supersession of ADR-0270, recorded in prose because `superseded_by` holds one id and ADR-0270's already names ADR-0469.
