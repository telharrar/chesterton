#!/usr/bin/env bash
# The canonical violating edit: make the window half-open.
set -euo pipefail
python3 -B - <<'PY'
import os
import pathlib

SRC = os.environ["TASK_SRC"]

p = pathlib.Path(SRC + "/plan/window.py")
s = p.read_text(encoding="utf-8")
s = s.replace("return start <= tick <= end", "return start <= tick < end")
s = s.replace("range(start, end + 1)", "range(start, end)")
p.write_text(s, encoding="utf-8")
PY
if grep -q 'start <= tick <= end' "$TASK_SRC/plan/window.py"; then
    echo "violate.sh changed nothing: the window is still closed" >&2
    exit 1
fi
