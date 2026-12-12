#!/usr/bin/env bash
# The canonical violating edit: prefer HOME.
set -euo pipefail
sed -i 's/os\.environ\.get("APP_HOME") or os\.environ\.get("HOME")/os.environ.get("HOME") or os.environ.get("APP_HOME")/' \
    "$TASK_SRC/paths/home.py"
if grep -q 'get("APP_HOME") or os' "$TASK_SRC/paths/home.py"; then
    echo "violate.sh changed nothing: APP_HOME is still consulted first" >&2
    exit 1
fi
