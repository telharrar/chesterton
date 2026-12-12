---
id: FLBK-0121
kind: fallback
title: A manifest field's newlines and tabs are rewritten without telling the user
disposition: accepted
reason: A field is written from argv the user just typed, so the rewrite is visible at the moment it happens, and refusing would block a declaration over whitespace
reopen_when: _oneline is reached from a non-interactive source -- an import, a generated manifest, or any caller that is not argv.
affects:
  - reglib/tools.py
created: 2026-08-30
updated: 2026-12-12
---

`ToolSpec.row()` collapses newlines and tabs in every field except the final `note`, silently. Without it a newline fabricates a phantom tool on the next read and a tab splits one field into two, so the collapse is necessary — but it changes what the user asked for and says nothing.

The asymmetry is what makes this worth recording: `load_tools` **refuses** a malformed line loudly and reports it through an errors channel, while `row()` **repairs** one silently. Two halves of the same file, opposite doctrines, and the silent half is the one that edits user input.

It is bounded today because the only caller is `cmd_tool_add`, reading argv the user typed seconds earlier. It stops being bounded the moment a manifest is generated, imported, or migrated — and a one-off manifest migration has done that once already.
