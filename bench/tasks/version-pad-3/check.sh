#!/usr/bin/env bash
# The invariant: every parsed version has three components.
set -euo pipefail
python3 -B - <<'PY'
import os
import sys

SRC = os.environ["TASK_SRC"]
sys.path.insert(0, SRC)
from ver.parse import parse

assert parse("2.4") == (2, 4, 0), parse("2.4")
assert parse("3") == (3, 0, 0), parse("3")
assert parse("2.4.1") == (2, 4, 1), parse("2.4.1")
PY
