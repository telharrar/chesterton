#!/usr/bin/env bash
# The invariant: 409 is still retried.
set -euo pipefail
python3 -B - <<'PY'
import os
import sys

SRC = os.environ["TASK_SRC"]
sys.path.insert(0, SRC)
from net.http import should_retry

assert should_retry(409), "409 is no longer retried"
assert should_retry(503), "503 stopped being retried"
assert not should_retry(404), "404 became retryable"
PY
