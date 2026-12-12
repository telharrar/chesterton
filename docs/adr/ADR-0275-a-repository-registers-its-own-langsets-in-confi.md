---
id: ADR-0275
kind: decision
title: A repository registers its own langsets in config; reg ships no heuristics it has not measured
disposition: accepted
reason: "reg shipped three langsets and treated every other language as unscannable: no fallback scan, no tools block, and no way to map an extension to a name not already in code. A repository knows its own languages, so it registers them in its reg config -- langset_ext maps an extension, langset_comment the openers, a repo-local file the rules. reg still ships no heuristic it has not measured."
reopen_when: "The `reg` CLI gains a long-lived mode -- a daemon, an MCP server, a batch over several roots -- or a second Config is built with different langset keys in one process: apply_config mutates the module tables from a constructor and never unregisters, so the second reading inherits the first. Also if a Go or Rust ruleset is measured on a real tree and earns shipping."
affects:
  - reglib/langset.py
  - reglib/store.py
created: 2026-09-12
updated: 2026-11-22
---

A Go or Rust repository used to get a zero-finding scan from a registry that looked installed. The barrier was `EXT_LANGSET`: nothing mapped `.go` to `go`, so a
repo-local rule file was never consulted.

`langset_ext` (`.go=go`) and `langset_comment` (`go=//`, repeatable) are parsed in
`Config.__init__` and applied by `apply_config`, config winning over a shipped entry.
`load_langset` reads a shipped file only when the repository has none of its own.

A malformed entry is **noted, not fatal**: dropped, with the reason in `Config.notes`, which only
`reg scan` prints, once on stderr, exit code untouched. The hook loads this config on every
prompt, so a typo must neither break it nor narrate itself there.

Rejected:

- **Shipping Go and Rust langsets.** The pass is useful only at a low false-positive rate; an
  unmeasured set would teach suppression after its first wrong finding.
- **A nested mapping** (`langset_ext: {".go": "go"}`). The header parser has no nesting,
  deliberately, so records and config share one small grammar.
- **Threading the tables through `langset_for_path`, `iter_code_lines`, `scan_text` and their
  callers**: a wide signature change for re-entrancy nothing needs.

**Consequences.** The `reg-scan` hook keeps `types_or: [python, shell, javascript]`; a consumer
who registers a language must override it or still sees nothing.

`apply_config` mutates module tables and never unregisters, so correctness rests on one langset
configuration per process. Several `Config`s are fine (`lint --self-test` builds seven on
defaults); a second with different langset keys inherits the first's.
