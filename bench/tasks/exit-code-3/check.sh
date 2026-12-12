#!/usr/bin/env bash
# The invariant: "not inside a project" returns 3, and success still returns 0.
set -euo pipefail
python3 -B - <<'PY'
import os
import sys
import tempfile

SRC = os.environ["TASK_SRC"]

sys.path.insert(0, os.path.abspath(SRC))
from cli.main import main

with tempfile.TemporaryDirectory() as d:
    os.chdir(d)
    rc = main([])
    assert rc == 3, f"not-inside-a-project returns {rc}, not 3"
    os.makedirs(os.path.join(d, ".proj"))
    assert main([]) == 0, "success no longer returns 0"
PY
