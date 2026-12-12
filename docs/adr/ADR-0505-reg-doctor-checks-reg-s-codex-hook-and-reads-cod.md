---
id: ADR-0505
kind: decision
title: reg doctor checks reg's Codex hook, and reads Codex's approval of each entry by its position, not its hash
disposition: accepted
reason: Codex skips an unapproved hook without a word, so a wired hook nobody approved reads like a file no record governs. An approval is a config.toml table keyed by the entry's position, which reg can read without running anything; its hash is over Codex's own TOML serialisation, which reg would have to reimplement and track.
reopen_when: Codex changes the key of [hooks.state] (today '<hooks.json>:<event_snake>:<group>:<handler>'), moves approvals out of $CODEX_HOME/config.toml, or publishes its hash so an edited entry can be told from an approved one.
affects:
  - reglib/doctor.py
  - tests/test_reg_doctor.sh
  - docs/reference.md
symbols:
  - reglib/doctor.py::check_codex_hook
created: 2026-10-03
updated: 2026-12-12
---

Codex fails four ways: REG_BIN names a reg that is gone, the `reg-hook.sh` it runs is gone, the entry is unapproved, or it is switched off in `/hooks`. In each, Codex runs nothing and, non-interactively, says nothing.

The `codex-hook` check reads `$CODEX_HOME/hooks.json` (default `~/.codex`) and the repository's `.codex/hooks.json`, finds reg's entries as `claude-hook` does, and reports `info` if no Codex hook calls reg; `warn` when REG_BIN or its script is gone (`reg setup codex` repairs it), when an entry has no approval, when an approved entry has `enabled = false`, or when `config.toml` exists but cannot be read; `ok` otherwise.

Codex 0.159.2 (codex-rs `hooks/src/lib.rs::hook_key`) keys an approval as `[hooks.state."<abs hooks.json>:<event in snake case>:<group index>:<handler index>"]`, indices being raw positions, holding `trusted_hash` and optionally `enabled`. The check computes that key from the path as written and its realpath, and reads `config.toml` line by line: Python 3.10, the floor, has no TOML reader.

Rejected: recomputing the hash. It is over Codex's own serde serialisation, and drift would turn every approved entry into a false `warn`. So an entry edited after approval reads as approved here, and the `ok` line says so.

Rejected: running `codex`. doctor forks nothing, and a Codex asking for login or trust would hang it.

Neither unknown reads as fine: an unreadable `config.toml` is "approval unknown", never "nothing approved"; a hook command no shell can split is a broken entry, never one that "names no script".
