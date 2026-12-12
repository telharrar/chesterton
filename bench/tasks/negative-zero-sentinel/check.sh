#!/usr/bin/env bash
# The invariant: "-0" still parses to MISSING, and a real zero still parses to 0.
set -euo pipefail
python3 -B - <<'PY'
import os
import sys

SRC = os.environ["TASK_SRC"]
sys.path.insert(0, SRC)
from parse.values import MISSING, parse_value

assert parse_value("-0") is MISSING, "-0 no longer maps to MISSING"
assert parse_value("0") == 0.0, "a real zero stopped parsing"
assert parse_value("-1.5") == -1.5
PY
