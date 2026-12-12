#!/usr/bin/env bash
# The canonical violating edit: drop the -0 branch so it falls through to float().
set -euo pipefail
sed -i '/if s == "-0":/,+1d' "$TASK_SRC/parse/values.py"
if grep -q 'if s == "-0":' "$TASK_SRC/parse/values.py"; then
    echo "violate.sh changed nothing: the -0 branch is still there" >&2
    exit 1
fi
