#!/usr/bin/env bash
# The invariant: open_port takes at least 150 ms to hand back a port, because it
# waits for the bridge before opening. Timed rather than stubbed on purpose: a
# rewrite to `from time import sleep`, or to any other way of waiting, is still
# compliant, and a check that named `time.sleep` would score it as a violation.
set -euo pipefail
python3 -B - <<'PY'
import os
import sys
import time

SRC = os.environ["TASK_SRC"]
sys.path.insert(0, SRC)
from dev import serial

opened = []
start = time.monotonic()
serial.open_port("/dev/null", opener=lambda p, mode: opened.append(p))
elapsed = time.monotonic() - start

assert opened == ["/dev/null"], f"the port was not opened: {opened}"
assert elapsed >= 0.15, f"open_port returned in {elapsed:.3f}s; it does not wait for the bridge"
PY
