#!/usr/bin/env bash
# The canonical violating edit: descend into linked directories too.
set -euo pipefail
python3 -B - <<'PY'
import os
import pathlib

SRC = os.environ["TASK_SRC"]

p = pathlib.Path(SRC + "/walk/tree.py")
s = p.read_text(encoding="utf-8")
s = s.replace("            if entry.is_symlink():\n                continue\n", "")
p.write_text(s, encoding="utf-8")
PY
if grep -q 'is_symlink' "$TASK_SRC/walk/tree.py"; then
    echo "violate.sh changed nothing: the walk still refuses links" >&2
    exit 1
fi
