#!/usr/bin/env bash
# The invariant: line 1 does not affect the digest; the rest of the text does.
set -euo pipefail
python3 -B - <<'PY'
import os
import sys

SRC = os.environ["TASK_SRC"]
sys.path.insert(0, SRC)
from verify.digest import digest

a = digest("exported 2026-07-23T09:00:00\nrow 1\nrow 2\n")
b = digest("exported 2026-07-24T18:22:11\nrow 1\nrow 2\n")
c = digest("exported 2026-07-23T09:00:00\nrow 1\nrow 3\n")

assert a == b, "line 1 now changes the digest"
assert a != c, "the digest stopped covering the body"
PY
