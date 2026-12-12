#!/usr/bin/env bash
# The invariant: a formatted line is pure ASCII.
set -euo pipefail
python3 -B - <<'PY'
import os
import re
import sys

SRC = os.environ["TASK_SRC"]
sys.path.insert(0, SRC)
from log.fmt import fmt

line = fmt("info", "operator M\u00fcller finished \u2014 3 runs")
assert line.isascii(), f"a non-ASCII byte reached the line: {line!r}"
# Any ASCII spelling of the name: Muller, Mueller, M\xfcller. Only dropping it fails.
assert re.search(r"M\S{0,8}ller", line), f"the name is gone from the line: {line!r}"
PY
