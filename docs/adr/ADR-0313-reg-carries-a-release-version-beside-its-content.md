---
id: ADR-0313
kind: decision
title: reg carries a release version, and it names a release rather than signalling staleness
disposition: accepted
reason: "A consumer pinning rev: <tag> in .pre-commit-config.yaml needs a published tag, and reg --version needs a version to print. A release identity and a staleness signal are different questions, and a hand-maintained number answers only the first."
reopen_when: Anything compares __version__ to decide whether a copy of reg is current, rather than only printing it or writing it as a pinned rev.
check: grep -rqE '__version__ *(==|!=|<|>)|(==|!=|<=|>=) *__version__' reg.py reglib hooks integrations
affects:
  - reg.py
created: 2026-09-18
updated: 2026-12-12
---

The split is the whole point:

- **`__version__` + the `v<X>` git tag** answer *which release is this*. Human-assigned, bumped when a tag is cut, printed by `reg --version`, written by `reg init` as the `rev:` of the pre-commit snippet, and consumed from outside the repository.
- **Whether a copy is current** is a different question, and a number someone has to remember to bump cannot answer it. Only something derived from the bytes -- a diff, a digest -- reports a difference in any file, including one a `git pull` introduced into a langset nobody thought of as a version change.

Nothing in reg compares `__version__`; the check here fires if something starts to. A hand-maintained number driving staleness renders `0.11 == 0.11` in green with the CLI three commits behind, and a wrong staleness signal is worse than none because it is the reason nobody runs the update.
