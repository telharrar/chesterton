---
id: TODO-0584
kind: deferred
title: A record directory reached through a symlink can point outside the checkout
disposition: open
reason: Config refuses a record_dirs or adr_dir that is absolute or starts with ../ (ADR-0347), but the test is on the text only. A checkout can commit docs/registry as a symlink to a directory outside it, and reg new and renumber --rewrite would then write there.
reopen_when: Closed when Config resolves each record directory with realpath and refuses one outside the repository root, with a test that commits such a symlink.
affects:
  - reglib/store.py
created: 2026-12-14
---

Found mapping section 3 of the 2026-12-13 security brief to tests. tests/test_reg_audit_edges.sh covers only the lexical ../escape case.
