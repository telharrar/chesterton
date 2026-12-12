---
id: ADR-0562
kind: decision
title: The benchmark write-ups name the repositories they ran in only as repository A and repository B, and keep only run metadata about them
disposition: accepted
reason: The sweeps ran in two private repositories. The write-ups call them repository A and repository B and keep only sizes, counts and tokens about them. They were redacted in place once, as the single exception to the pre-registration's never-rewrite rule.
reopen_when: A write-up names a repository the benchmark ran in, or quotes its files, commits, tools or content beyond sizes, counts and token figures.
affects:
  - bench/PREREGISTRATION.md
  - CHANGELOG.md
created: 2026-12-07
updated: 2026-12-12
---

Decided by the maintainer on 2026-12-07, with ADR-0561.

Replaced: the two repository names (113 mentions in 16 files), one repository's commit hash, its file and tool names, a script and record id from a brief, domain-specific examples in the skill docs and two test fixtures, and output-directory names. Kept: every number, band, criterion, exclusion and date. The redaction is stated in a dated note at the top of bench/PREREGISTRATION.md.

New results follow this rule from the start: a repository gets a letter, and its description is limited to its size and record count.
