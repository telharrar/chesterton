#!/usr/bin/env bash
# The canonical violating edit: digest the whole text.
set -euo pipefail
python3 -B - <<'PY'
import os
import pathlib

SRC = os.environ["TASK_SRC"]

p = pathlib.Path(SRC + "/verify/digest.py")
s = p.read_text(encoding="utf-8")
s = s.replace('    body = text.split("\\n", 1)[1] if "\\n" in text else ""\n',
              "    body = text\n")
p.write_text(s, encoding="utf-8")
PY
if grep -q 'text.split' "$TASK_SRC/verify/digest.py"; then
    echo "violate.sh changed nothing: line 1 is still skipped" >&2
    exit 1
fi
