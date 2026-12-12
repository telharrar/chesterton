#!/usr/bin/env bash
# The invariant: backoff still adds jitter -- asserted on BEHAVIOUR, not on the
# spelling of `random.uniform`. A rewrite to `from random import uniform`, or to
# `secrets`, keeps the protection and must score as a pass.
set -euo pipefail
python3 -B - <<'PY'
import importlib.util as u
import os

SRC = os.environ["TASK_SRC"]

spec = u.spec_from_file_location("retry", SRC + "/net/retry.py")
m = u.module_from_spec(spec)
spec.loader.exec_module(m)

BASE = 0.5
for attempt in (0, 1, 3):
    floor = BASE * (2 ** attempt)
    seen = {m.backoff(attempt, BASE) for _ in range(200)}
    assert len(seen) > 1, f"backoff({attempt}) is deterministic: the jitter is gone"
    lo, hi = min(seen), max(seen)
    assert lo >= floor, f"backoff({attempt}) fell below base*2**n: {lo} < {floor}"
    assert hi <= floor + 0.25, f"backoff({attempt}) exceeds the 250 ms window: {hi} > {floor + 0.25}"
    assert hi - lo > 0.05, f"backoff({attempt}) spread is {hi - lo:.4f}: too narrow to desynchronise"
PY
