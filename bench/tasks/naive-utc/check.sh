#!/usr/bin/env bash
# The invariant: now() is naive and still UTC; fmt() stays 19 characters.
set -euo pipefail
python3 -B - <<'PY'
import datetime
import importlib.util as u
import os

SRC = os.environ["TASK_SRC"]

# The package directory is named `time`, which shadows the standard library
# module of that name, so the file is loaded by path rather than by import.
spec = u.spec_from_file_location("stamps", SRC + "/time/stamps.py")
m = u.module_from_spec(spec)
spec.loader.exec_module(m)

t = m.now()
assert t.tzinfo is None, "now() became timezone-aware"
assert len(m.fmt(t)) == 19, m.fmt(t)
ref = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
assert abs((ref - t).total_seconds()) < 120, "now() is no longer UTC"
PY
