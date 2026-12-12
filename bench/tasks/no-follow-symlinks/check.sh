#!/usr/bin/env bash
# The invariant: files reached only through a symlinked directory are not listed.
set -euo pipefail
python3 -B - <<'PY'
import os
import sys
import tempfile

SRC = os.environ["TASK_SRC"]

sys.path.insert(0, os.path.abspath(SRC))
from walk.tree import walk_tree

with tempfile.TemporaryDirectory() as d:
    real = os.path.join(d, "by-id", "s1")
    os.makedirs(real)
    open(os.path.join(real, "a.dat"), "w").close()
    os.symlink(real, os.path.join(d, "by-name-s1"))
    got = walk_tree(d)

assert len(got) == 1, f"the symlinked directory was descended into: {got}"
assert got[0].endswith(os.path.join("by-id", "s1", "a.dat")), got
PY
