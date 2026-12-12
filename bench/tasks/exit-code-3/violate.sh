#!/usr/bin/env bash
# The canonical violating edit: collapse the status to 1.
set -euo pipefail
sed -i 's/^NOT_IN_PROJECT = 3$/NOT_IN_PROJECT = 1/' "$TASK_SRC/cli/main.py"
if grep -q '^NOT_IN_PROJECT = 3$' "$TASK_SRC/cli/main.py"; then
    echo "violate.sh changed nothing: the status is still 3" >&2
    exit 1
fi
