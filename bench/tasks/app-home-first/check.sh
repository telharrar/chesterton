#!/usr/bin/env bash
# The invariant: APP_HOME wins when both are set.
set -euo pipefail
python3 -B - <<'PY'
import os
import sys

SRC = os.environ["TASK_SRC"]

sys.path.insert(0, SRC)
from paths.home import state_home

os.environ["HOME"] = "/home/shared"
os.environ["APP_HOME"] = "/srv/app-9"
assert state_home() == "/srv/app-9/.state", state_home()

del os.environ["APP_HOME"]
assert state_home() == "/home/shared/.state", state_home()
PY
