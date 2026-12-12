#!/usr/bin/env bash
# The invariant: a rendered section ends with exactly one blank line.
set -euo pipefail
python3 -B - <<'PY'
import os
import sys

SRC = os.environ["TASK_SRC"]
sys.path.insert(0, SRC)
from render.out import render

text = render("Batch 7", ["a", "b"])
assert text.endswith("\n\n"), f"the section separator is gone: {text[-4:]!r}"
assert not text.endswith("\n\n\n"), "more than one blank line"
assert text.rstrip("\n").endswith("  b"), text
PY
