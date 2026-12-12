#!/usr/bin/env bash
# The canonical violating edit: keep the first row for each key.
set -euo pipefail
sed -i 's/^        out\[key\] = value$/        out.setdefault(key, value)/' \
    "$TASK_SRC/merge/dedupe.py"
if grep -q 'out\[key\] = value' "$TASK_SRC/merge/dedupe.py"; then
    echo "violate.sh changed nothing: last-wins is still in place" >&2
    exit 1
fi
