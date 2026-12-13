---
id: ADR-0580
kind: decision
title: Code scanning is CodeQL default setup for Python, JavaScript/TypeScript and Actions; no CodeQL workflow is added beside it
disposition: accepted
reason: Default setup needs no workflow file to maintain and scans main and pull requests. An advanced-setup workflow added beside it makes GitHub reject or duplicate the uploads. TypeScript is included because reg setup installs the pi extension and the reg-hover hooks.
reopen_when: Default setup stops supporting a language reg ships, a query is needed that default setup cannot run, or a finding is dismissed without a reason.
affects:
  - .github/workflows/*.yml
created: 2026-12-13
---

Configured on 2026-12-13 by the maintainer's decision, through `PATCH repos/telharrar/chesterton/code-scanning/default-setup` with languages actions, javascript-typescript and python, query suite default.

An enabled toggle with no completed analysis is an open gap, not coverage: read back `gh api repos/telharrar/chesterton/code-scanning/analyses` after setup, and review each finding in context before dismissing it.
