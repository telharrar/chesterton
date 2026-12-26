---
id: ADR-0530
kind: decision
title: The repository is a Hermes skills tap; the shipped skills meet the Agent Skills spec and pass Hermes's scanner
disposition: accepted
reason: "Hermes lists every skills/<name>/SKILL.md in a repository added as a tap, so the layout needed nothing new. What could fail unseen is its scanner: a dangerous verdict blocks the install even with --force, and reg-curate-docs got one from a single bullet warning against an edit to AGENTS.md. A test runs Hermes's own scanner where Hermes is installed."
reopen_when: Hermes refuses or quarantines a shipped skill, stops copying a skill's whole directory (SCHEMA.md and TOOLS.md would be lost), or gains a frontmatter field for a required binary.
check: bash tests/check-suite.sh tests/test_reg_skills_portable.sh
affects:
  - skills/decision-registry/SKILL.md
  - skills/reg-curate-docs/SKILL.md
  - tests/test_reg_skills_portable.sh
  - tests/_hermes_skill_check.py
created: 2026-11-22
updated: 2026-12-26
---

Checked 2026-11-22 against Hermes Agent v0.23.3. Its GitHub source (tools/skills_hub_github.py) downloads the whole skill directory from a pinned tree, so supporting files at the skill root are kept. Its scanner (tools/skills_guard.py) scores an imperative bullet with an editing verb that names AGENTS.md as critical persistence.

Hermes linter warnings left alone: a top-level version (it would need a bump each release, and Hermes detects updates by tree sha), a 60-character description (Claude Code routes on the full one), and a 'When to Use' heading (the triggers are in the description).

CI has no Hermes, so there the suite runs only its spec half and says it skipped the rest.
