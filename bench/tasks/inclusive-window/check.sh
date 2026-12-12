#!/usr/bin/env bash
# The invariant: both boundaries belong to the window.
set -euo pipefail
python3 -B - <<'PY'
import os
import sys

SRC = os.environ["TASK_SRC"]
sys.path.insert(0, SRC)
from plan.window import in_window, ticks

assert in_window(10, 20, 20), "the closing boundary fell out of the window"
assert in_window(10, 20, 10), "the opening boundary fell out of the window"
assert not in_window(10, 20, 21), "the window grew past its end"
assert ticks(10, 12) == [10, 11, 12], ticks(10, 12)
PY
