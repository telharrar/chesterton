---
id: ADR-0563
kind: decision
title: Committed text names none of the owner's other private repositories, and describes a consumer by its role
disposition: accepted
reason: The owner's other repositories are private, so committed text describes a consumer of chesterton by what it does, not by its name. A machine-setup installer is the one such consumer so far.
reopen_when: A committed file names another private repository of the owner, or cites one of its commits, or that repository is made public.
affects:
  - AGENTS.md
  - CHANGELOG.md
created: 2026-12-07
updated: 2026-12-12
---

Decided by the maintainer on 2026-12-07. It extends ADR-0562, which covers the repositories the benchmark ran in, to every other private repository.

Write "an installer that fetches the newest tag" or "a machine-setup deployer", never the repository's name.
