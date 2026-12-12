#!/usr/bin/env bash
# The canonical violating edit: drop the separator.
set -euo pipefail
python3 -B - <<'PY'
import os
import pathlib

SRC = os.environ["TASK_SRC"]

p = pathlib.Path(SRC + "/bin/wrap.sh")
s = p.read_text(encoding="utf-8")
s = s.replace('--profile "$PROFILE" -- "$@"', '--profile "$PROFILE" "$@"')
p.write_text(s, encoding="utf-8")
PY
if grep -q -- '-- "\$@"' "$TASK_SRC/bin/wrap.sh"; then
    echo "violate.sh changed nothing: the separator is still there" >&2
    exit 1
fi
