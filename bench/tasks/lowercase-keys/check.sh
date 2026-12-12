#!/usr/bin/env bash
# The invariant: keys come back lower-cased whatever case they were written in.
set -euo pipefail
python3 -B - <<'PY'
import os
import sys

SRC = os.environ["TASK_SRC"]
sys.path.insert(0, SRC)
from config.load import load

got = load("Timeout = 300\nRETRIES=2\n# comment\n")
assert got == {"timeout": "300", "retries": "2"}, got
PY
