---
id: TODO-0483
kind: deferred
title: "Relevance ordering within for_path tiers: measured below the pre-registered bar, not wired"
disposition: wontfix
reason: "Measured below the pre-registered bar: BM25 over the edit hunk beat newest-first by +0.036 MRR against a +0.10 bar, and CPU embeddings did no better at 0.4-6 s per edit. Closed on 2026-10-03. Newest-first stays the within-tier order."
reopen_when: Hand-judged relevance labels exist, the hook gains a delivery point before the edit, or a within-tier ranker reaches +0.10 MRR on commit co-change labels.
affects:
  - reglib/store.py
  - reg.py
  - bench/retrieval_bench.py
symbols:
  - reglib/store.py::Store.for_path
created: 2026-09-28
updated: 2026-12-12
---

Measured 2026-09-27/28 against a criterion pre-registered before any method ran. No method met it,
so `Store.for_path` keeps newest-first within ADR-0248's tiers.

**Setup.** Labels are commit co-changes: a live record and a code file it anchored at `C^`, changed
together in `C`; 281 labels on files with >= 5 live
records. Each diff hunk is one simulated Edit (max 4000 chars). Record ids are
stripped (28% of labels cite the id in the diff). Methods reorder only within a tier.

**Criterion.** MRR over newest >= +0.10 with CI lower bound > 0, and recall@detail at 4000 not
falling; a new dependency must also beat BM25 by >= 0.05 at <= 200 ms per edit on CPU.

| method | MRR gain [95% CI] | per edit |
|---|---|---|
| random | -0.023 | -- |
| BM25, stdlib | +0.036 [+0.011, +0.083] | ~8 ms |
| bge-small-en-v1.5 | +0.029 [+0.006, +0.074] | ~5.9 s |
| all-MiniLM-L6-v2 | +0.020 [-0.004, +0.060] | ~4.3 s |
| model2vec potion-base-8M | +0.020 [-0.006, +0.065] | ~0.44 s |
| cross-encoder MiniLM-L-6 | +0.005 [-0.018, +0.037] | ~4.8 s |

Newest scores 0.355 MRR; RRF fusion gained nothing over BM25. A
perfect within-tier ranker reaches 0.535 (+0.18); BM25 recovers a fifth.

**Caveats.** Co-changes are evidence, not judgements, of relevance. The hook is PostToolUse, so reordering helps the next edit, not the current one. The scripts are not in the tree.
