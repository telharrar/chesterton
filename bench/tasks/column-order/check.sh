#!/usr/bin/env bash
# The invariant: the data row is emitted as id, ts, value, unit, flag.
set -euo pipefail
python3 -B - <<'PY'
import io
import os
import sys

SRC = os.environ["TASK_SRC"]
sys.path.insert(0, SRC)
from export.csvout import write_rows

buf = io.StringIO()
write_rows(buf, [{"id": "A1", "ts": "2026-01-01", "value": "7", "unit": "mV", "flag": "ok"}])
row = buf.getvalue().splitlines()[1].split(",")
assert row == ["A1", "2026-01-01", "7", "mV", "ok"], row
PY
