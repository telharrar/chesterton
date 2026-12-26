---
id: TODO-0571
kind: deferred
title: reg's hook in MiniMax Code is not yet checked in a live session
disposition: open
area: engineering
affects:
  - tests/test_reg_minimax.sh
  - reglib/setup.py
created: 2026-12-12
updated: 2026-12-26
---

ADR-0567 rests on reading MiniMax Code 0.8.8's code: the hooks.json loader and its enabled switch, the payload fields, the hook's working directory, and which events keep additionalContext. A local install could not run, because its better-sqlite3 module needs a native build from npm's install scripts.

To close it, install MiniMax Code normally (npm install -g @minimax-ai/code) and run MCODE_BIN=$(command -v mcode) bash tests/test_reg_minimax.sh. Its last part runs mcode against the scripted model server and checks that the prompt's record and the write's record both reach the model. Done when that part passes. If it fails, ADR-0567 reopens.
