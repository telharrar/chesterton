---
id: ADR-0529
kind: decision
title: The GitHub Action posts reg report as one pull-request comment it edits in place, and gates on reg lint; the comment is best-effort
disposition: accepted
reason: A reviewer sees the diff but not the reasons behind the code it changes, so a record can be undone in review without anyone noticing. One comment, edited on each push, puts those reasons beside the diff without a new comment per push. A fork's token cannot comment, so a failed post is a warning; lint stays the only gate.
reopen_when: The Action edits a comment it did not write, fails a check because a comment could not be posted, or reviewers report the comment as noise they skip.
check: bash tests/check-suite.sh tests/test_reg_report.sh
affects:
  - action.yml
  - integrations/github/report.sh
  - reglib/report.py
  - tests/test_reg_report.sh
  - reg.py
symbols:
  - reg.py::cmd_report
created: 2026-11-22
updated: 2026-12-26
---

Built 2026-11-22.

The report is a reg command, so it runs and is tested without GitHub; the Action only fetches the base, posts and lints. It runs the reg in the action's own checkout (github.action_path), so nothing is installed and reg's sources never enter the workspace lint walks.

A comment is ours only when a bot wrote it and it starts with the marker <!-- chesterton:report -->; a person who quotes the marker keeps their comment.

The workflow should use pull_request, not pull_request_target: the Action reads the pull request's files, which on pull_request_target would be untrusted code with a write token.

A deleted file keeps its heading: its records are the ones most likely to need retiring, and lint's dangling-glob error is the gate that makes that happen.
