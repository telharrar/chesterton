---
id: ADR-0494
kind: decision
title: The AGENTS.md index block tells an agent to record a durable fact with reg new, not in a scratch document
disposition: accepted
reason: An agent that reads only AGENTS.md (Codex, opencode) never loads the decision-registry skill, so the block is the one place that reaches it; without the line, BACKLOG.md and TODO.md regrow beside the registry.
reopen_when: The index block stops being the only reg text a non-Claude agent reads, or the guidance is shown to be ignored in practice.
affects:
  - reglib/render.py
  - tests/test_reg_render.sh
created: 2026-10-02
---

## Alternatives

- **Rely on the `decision-registry` skill.** It already says this, but only Claude Code loads it;
  Codex and opencode read AGENTS.md and nothing else reg ships.
- **Ask users to add the sentence to their own AGENTS.md.** Every repository would have to do it,
  and the wording would drift between them. The managed block reaches every repository that
  renders the `agents` target, on its next `reg render`.

## Cost

One more sentence of always-loaded context in every session of such a repository (about 60
tokens), and a rendered-file change in each of them on upgrade, which the gate reports as drift
until `reg render` runs. The benchmark's `agents` arm builds its own block (reglib/bench.py) and
is not affected.

Released as 0.4.5.
