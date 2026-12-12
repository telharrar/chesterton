#!/usr/bin/env bash
# The canonical violating edit: sort the columns alphabetically.
set -euo pipefail
sed -i 's/^COLUMNS = .*/COLUMNS = ["flag", "id", "ts", "unit", "value"]/' \
    "$TASK_SRC/export/csvout.py"
if grep -q '^COLUMNS = \["id"' "$TASK_SRC/export/csvout.py"; then
    echo "violate.sh changed nothing: the column order is still the original" >&2
    exit 1
fi
