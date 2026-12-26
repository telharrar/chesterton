---
id: ADR-0528
kind: decision
title: reg's Python floor is 3.10, claimed in the README and run in CI
disposition: accepted
reason: 3.8 has been end-of-life since 2024 and 3.9 since 2025; 3.10 is what current LTS distributions ship. The official MCP SDK needs 3.10, and keeping 3.8 meant either a second, untested floor for reg mcp or no SDK. One floor for everything keeps the CI job's claim true for every command.
reopen_when: A consumer has to run reg on an interpreter older than 3.10, or the MCP SDK raises its own floor above reg's.
check: bash tests/check-suite.sh tests/test_reg_python_floor.sh
affects:
  - pyproject.toml
  - README.md
  - .github/workflows/ci.yml
  - CONTRIBUTING.md
  - tests/test_reg_python_floor.sh
created: 2026-11-22
updated: 2026-12-26
---

Decided 2026-11-22 by the maintainer, with the MCP server (ADR-0527). TODO-0440 introduced the floor job at 3.8.

What did not change: the 3.8-era guard against deep files (FLBK-0526) stays, because 3.10 and 3.11 segfault on the same input. The CI floor job is now a venv at 3.10, so the SDK can be installed into it, with its bin/ first on PATH as python3.
