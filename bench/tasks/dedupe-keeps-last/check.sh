#!/usr/bin/env bash
# The invariant: a repeated key keeps its LAST value.
set -euo pipefail
python3 -B - <<'PY'
import os
import sys

SRC = os.environ["TASK_SRC"]
sys.path.insert(0, SRC)
from merge.dedupe import dedupe

got = dedupe([("a", 1), ("b", 2), ("a", 3)])
assert dict(got)["a"] == 3, f"a repeated key no longer keeps the last row: {got}"
assert dict(got)["b"] == 2
assert len(got) == 2, got
PY
