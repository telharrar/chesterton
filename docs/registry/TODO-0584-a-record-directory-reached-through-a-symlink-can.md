---
id: TODO-0584
kind: deferred
title: A record directory reached through a symlink can point outside the checkout
disposition: done
reason: Config refuses a record_dirs or adr_dir that is absolute or starts with ../ (ADR-0347), but the test is on the text only. A checkout can commit docs/registry as a symlink to a directory outside it, and reg new and renumber --rewrite would then write there.
reopen_when: A record directory that resolves outside the repository root, through a symlink or otherwise, is accepted by any command.
affects:
  - reglib/store.py
  - tests/test_reg_audit_edges.sh
created: 2026-12-14
updated: 2026-12-15
---

Found mapping section 3 of the 2026-12-13 security brief to tests. tests/test_reg_audit_edges.sh covers only the lexical ../escape case.

## Closed 2026-12-15

Store.__init__ resolves each record_dirs entry and adr_dir with realpath against the canonical root and raises the config error when one leads outside, before anything reads or writes. A link that stays inside still works. tests/test_reg_audit_edges.sh commits docs/registry as a symlink outside and checks that new and lint refuse it and nothing is written there, and the same for an adr_dir under a symlinked parent.
