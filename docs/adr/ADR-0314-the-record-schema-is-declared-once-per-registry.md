---
id: ADR-0314
kind: decision
title: The record schema is declared once per registry, and never guessed
disposition: accepted
reason: reg removed a kind once (ADR-0150 removed `format`), and a consumer pins a v* release tag while running whatever reg is on their PATH -- so two vintages reading one registry is the normal case. Without a declared schema the symptom of that mismatch is `unknown kind 'format'`, which blames the record for the tool being old.
reopen_when: A per-record schema field is added, or the gate stops refusing a declared schema this reg cannot honour.
check: bash tests/check-suite.sh tests/test_reg_schema.sh
affects:
  - reglib/store.py
  - .reg/config
  - tests/test_reg_schema.sh
created: 2026-09-18
updated: 2026-12-26
---

**Per registry, not per record.** Frontmatter is injected on every prompt touching an anchored
file, so a `schema:` line per record would restate one fact hundreds of times. One declaration in `.reg/config`, written by `reg init`.

**An absent key is the only silent path:**

| declared | behaviour |
|---|---|
| absent | read as this reg's own; older registries keep working |
| lower or equal | read; a newer reg must read its own history |
| higher | **refused**, both numbers named; records may all be misparsed |
| not a number | **refused**, value quoted, both ways out named |

**Unreadable is refused, not assumed.** A non-integer used to be noted and `SCHEMA_VERSION`
assumed: records parsed against a number nobody wrote, while `reg doctor` printed `[ok]`. The refusal names both ways out --
write the number, or remove the key -- so a registry that deliberately declares none is not told
it must.

**Forgetting to bump is safe.** Unlike `__version__` (ADR-0313), where a forgotten bump gives a
wrong answer, here it degrades to today's behaviour: `unknown-kind` still blocks.

Bump `SCHEMA_VERSION` only when records become unreadable across versions: a kind removed, a
required field added, a field's meaning changed; not for an optional field.

`tests/test_reg_schema.sh` pins every row, each refusal's wording (neither says `unknown kind`),
and that an unreadable value reaches the CLI as one line, not a traceback.
