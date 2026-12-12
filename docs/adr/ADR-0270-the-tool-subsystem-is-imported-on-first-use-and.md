---
id: ADR-0270
kind: decision
title: The tool subsystem is imported on first use and can be switched off in config
disposition: accepted
reason: "tools.py is 1562 lines most repositories never use, and it was imported at startup by reg.py, store.py and lint.py -- so a defect in it broke reg hook for everyone. Lazy import confines the blast radius; tools: off makes the opt-out a statement rather than an absence."
reopen_when: A second module imports tools at load time, or anything but a reg tool command imports it in a run where store.tools_enabled is False.
check: grep -nE '^from (reglib|\.) import tools' reg.py reglib/*.py | grep -v tools.py
superseded_by: ADR-0469
affects:
  - reg.py
  - reglib/store.py
  - reglib/lint.py
  - reglib/tools.py
  - reglib/doctor.py
created: 2026-09-12
updated: 2026-11-22
---

`store.tools_enabled(config, root)` is the one predicate for whether the subsystem is live: `anchors.tools_manifest_exists` (the filesystem half) AND no `tools: off`. The store, lint and reg's scan pass all ask through it, so they cannot disagree, and `reglib/tools.py` is imported only where it says yes or by a `reg tool` command. Those commands read `Config.tools_mode` instead and refuse under `tools: off` (ADR-0469); which values count as off is ADR-0470.

`tools: off` also silences the hook's tools block, with nothing written for it: the block is behind `st.tools`, which `Store.load` no longer fills.

Hiding `reg tool` from `--help` was not done: the parser is built before the root is known, and a second parse to hide one line is not worth the shape. The `tool` help line names the key unconditionally.

The cost: `import reg` no longer proves the tool module is present. A copy missing `reglib/tools.py` imports clean and fails at the first `reg tool`. Anything that checks a copy of reg by importing it has to CALL `reg._tools()` as well, and a second lazy accessor added to reg.py has to be called there too, or the check stops proving anything about the module behind it.
