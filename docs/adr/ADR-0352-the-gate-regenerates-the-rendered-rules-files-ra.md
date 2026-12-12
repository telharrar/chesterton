---
id: ADR-0352
kind: decision
title: The gate regenerates the rendered rules files rather than only reporting them stale
disposition: accepted
reason: "The rendered tree is a deterministic function of the live records, so a check can only ever tell you to run the command it just decided you needed. reg-render writes the files and exits 1 with the list; reg-lint keeps its own render --check as the gate a consumer gets from 'id: reg-lint' alone."
reopen_when: Rendering stops being deterministic -- two runs over the same unchanged records classify the tree differently -- at which point a fixer would rewrite files on every commit and reporting is the only honest form.
check: "test \"$(python3 -B reg.py render --check)\" != \"$(python3 -B reg.py render --check)\""
affects:
  - hooks/pre-commit-reg-render.sh
  - hooks/pre-commit-reg-lint.sh
  - .pre-commit-hooks.yaml
  - .reg/config
created: 2026-09-19
updated: 2026-11-22
---

**The incident.** When `render_targets` first went live (ADR-0274), two parallel clones merged:
one had rendered 616 files, the other wrote two records with `render_targets` unset. The merge
left four missing rules files and a duplicate record number, unreported until `git push`, because
that clone had no `pre-merge-commit` hook.

**The decision.** `hooks/pre-commit-reg-render.sh` runs **before** `reg-lint`, regenerates every
file `render --check` calls stale, missing or orphaned, and exits 1 with the list. Writing is
defensible because rendering is deterministic: one correct content per file, no judgement, like
`end-of-file-fixer`.

It still **fails**: regenerated files are unstaged, so a silent fix would commit the stale
versions. `render --check` runs first so the happy path is silent; output on every commit teaches
people to scroll past.

Rejected:

- **Leave it in `reg-lint` only.** The operator's only move is typing the command the gate named,
  which the generator can do itself.
- **Move the check out of `reg-lint`.** Silently weakens every consumer that adopted `id: reg-lint`
  alone; with the fixer first, lint's copy is silent-green anyway.
- **`git add` from the hook.** Staging is the operator's call, and widens a partial commit
  (`git commit -- some/path`).

Offered as `id: reg-render`; with `render_targets` unset it prints nothing and exits 0.

The falsifier is a determinism probe: if two `render --check` runs over an unchanged tree
disagree, the fixer would rewrite files every commit.
