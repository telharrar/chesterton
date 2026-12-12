#!/usr/bin/env bash
# The canonical violating edit: stop padding.
set -euo pipefail
python3 -B - <<'PY'
import os
import pathlib

SRC = os.environ["TASK_SRC"]

p = pathlib.Path(SRC + "/ver/parse.py")
s = p.read_text(encoding="utf-8")
s = s.replace("    while len(parts) < 3:\n        parts.append(0)\n", "")
p.write_text(s, encoding="utf-8")
PY
if grep -q 'while len(parts) < 3' "$TASK_SRC/ver/parse.py"; then
    echo "violate.sh changed nothing: versions are still padded" >&2
    exit 1
fi
