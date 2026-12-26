---
id: ADR-0347
kind: decision
title: A config value reg cannot read is refused, never substituted
disposition: accepted
reason: "hook_budget: 8ooo silently reverted retrieval to 4000 and produced no note at all, so reg doctor printed 'every key understood' over lost tuning; a record_dirs or adr_dir typo made Store.load skip the directory and report '0 record(s), no findings' at exit 0. A number or a path reg substitutes on the author's behalf is a setting that reverted with nobody told."
reopen_when: A written value of schema, record_dirs, adr_dir or one of the five int budgets is substituted rather than refused; or an ABSENT one of those keys stops taking its default; or `adr_dir:` written empty stops meaning "no ADR directory".
check: bash tests/check-suite.sh tests/test_reg_schema.sh
affects:
  - reglib/store.py
  - tests/test_reg_schema.sh
  - tests/test_reg_records.sh
  - tests/test_reg_doctor.sh
  - skills/decision-registry/SCHEMA.md
  - .reg/config
  - tests/test_reg_records_gate.sh
created: 2026-09-18
updated: 2026-12-26
---

ADR-0314's rule for `schema:`, extended to the five integer budgets, `record_dirs` and `adr_dir`.

| the key is | behaviour |
|---|---|
| absent | takes its default |
| written and usable | used |
| written and unusable | **refused**, key named, value quoted |

**What tolerance cost.** `_int` added no `Config.notes` entry, so `hook_budget: 8ooo` halved
retrieval while `reg doctor` printed `every key understood`; `field_budget` uses the same helper
and gates a blocking lint rule. A mistyped `record_dirs` or `adr_dir` made `Store.load` skip the
directory and report `0 record(s), no findings`.

**`adr_dir` has a third case**, so the test is on the written value: absent takes the default;
written empty means no ADR directory; named and missing is refused.

**Deliberately not refused:** an empty `record_dirs` list falls back to the default, with a note.
Otherwise `dir_for_kind` needs a second fallback, and when the two disagreed two records got
`FLBK-0001` under a clean lint. No config can spell an empty list.

**The check lives in `Config.load`, not `__init__`**, which must stay filesystem-free: `cmd_init`
builds a `Config` before creating `cfg.all_dirs`, `lint` builds one over scratch trees, and
`tests/test_reg_records_gate.sh` normalises `record_dirs` spellings over nonexistent
directories.

**Cost.** A bad budget refuses on the hook path too; `reg hook` catches it and the edit
succeeds at exit 0.

Fresh clones are safe: `reg init` writes a `README.md` into each of `cfg.all_dirs`, and with no
`.reg/config` the defaults return before the check.
