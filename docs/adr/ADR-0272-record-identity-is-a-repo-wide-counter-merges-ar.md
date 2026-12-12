---
id: ADR-0272
kind: decision
title: Record identity is a repo-wide counter; merges are gated and collisions repaired, not prevented
disposition: accepted
reason: Integers keep an adopting repository's filenames and citations; allocation fetches and walks every ref first, so collisions are rare, and reg renumber --collisions repairs one that lands anyway.
reopen_when: "A second team adopts reg and asks for hash ids, or duplicate ids reach main more than once per hundred records with allocate_from: refs on."
affects:
  - reglib/store.py
  - reglib/renumber.py
  - .pre-commit-hooks.yaml
  - .pre-commit-config.yaml
created: 2026-09-12
updated: 2026-11-22
---

## Context

`Store.next_number()` is `max(on disk) + 1`. Two clones allocated 0246–0251 on
2026-09-10/11; one merge landed six `duplicate-id` errors on `main` with no gate
firing, because a clean merge commit skips the pre-commit stage and reg-lint was not in
the push stage.

## Decision

The number stays the identity. Two mechanisms make collisions survivable instead of
impossible: `reg-lint` runs at `pre-commit`, `pre-merge-commit` and `pre-push`, and
`reg renumber` repairs a collision by moving one record and carrying its citations.

## Alternatives rejected

- **Hash ids** (Beads' answer), rejected 2026-09-12: they would rename every record an
  adopter has and break every citation on day one.
- **A counter file reserved per clone**: needs coordination that a plain checkout
  does not have.
- **Refusing to allocate without a fresh `git fetch`**: makes `reg new` need network.

## Consequences

A collision costs one `renumber` per moved record and a hand pass over prose citations
of an ambiguous id. It cannot reach `origin/main` unnoticed.

## Allocation

`reg new` fetches (advisory, 5s per git call) and walks every ref before allocating, so it never needs the network: a failed fetch still walks the refs on disk. `reg renumber --collisions` keeps the record whose introducing commit is on `@{upstream}`, else the older `created:`, else the smaller path, and rewrites citations added on the loser's side; every other site is printed.
