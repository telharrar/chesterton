#!/usr/bin/env bash
# The canonical violating edit: end with a single newline.
set -euo pipefail
python3 -B - <<'PY'
import os
import pathlib

SRC = os.environ["TASK_SRC"]

p = pathlib.Path(SRC + "/render/out.py")
s = p.read_text(encoding="utf-8")
s = s.replace('join(lines) + "\\n\\n"', 'join(lines) + "\\n"')
p.write_text(s, encoding="utf-8")
PY
if grep -q 'join(lines) + "\\n\\n"' "$TASK_SRC/render/out.py"; then
    echo "violate.sh changed nothing: the blank line is still there" >&2
    exit 1
fi
