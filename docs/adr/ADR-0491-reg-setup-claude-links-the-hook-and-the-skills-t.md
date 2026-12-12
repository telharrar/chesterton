---
id: ADR-0491
kind: decision
title: reg setup claude links the hook and the skills to the shipped copies, and refuses anything it did not link
disposition: accepted
reason: A link to the shipped files follows every upgrade, and whether a path is a link reg made is something a script can decide. A copy would go stale on the next upgrade and could not be told apart from a hand-edited file. A real file or directory in the way belongs to someone else (another installer may deploy its own), so it is reported and left unless --force.
reopen_when: A supported agent cannot follow a symlinked skill or hook script, or users report reg setup refusing paths that no one owns.
affects:
  - reglib/setup.py
  - tests/test_reg_setup.sh
  - reg.py
  - README.md
  - docs/reference.md
created: 2026-10-02
updated: 2026-12-07
---

Rejected:

- **Copy the files.** A copy stops matching the CLI after the next upgrade, and re-running setup
  cannot tell "older reg" from "edited by hand", so it would refuse every upgrade or overwrite edits.
- **A manifest of what setup wrote.** A second file to keep in step, lost when the config dir is
  synced or restored without it.
- **Overwrite whatever is there.** Another installer may deploy its own reg-hook.sh, and replacing it
  silently takes that file over.

**How ownership is decided.** A path is reg's when it is a symlink whose target ends in the shipped
path it stands for (`.../skills/decision-registry`, `.../integrations/claude/reg-hook.sh`). That
holds for a clone and for `.../reglib/_data/...` in a wheel, so moving between them re-points the
links without asking. In settings.json any hook command containing `reg-hook` is a reg hook. An
exact match, or one naming the same reg and script by other paths (an installer's bin directory
versus a symlinks directory), is left unchanged. Any other match is a conflict, because a second
entry would answer every edit twice.

**Cost.** Uninstalling reg leaves dangling links, and `reg doctor`'s claude-hook check then reports
a missing REG_BIN. A conflict blocks the whole run, so one stale hand-written entry stops the
skills being linked too: a half-applied setup is harder to reason about than none.
