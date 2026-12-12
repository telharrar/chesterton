#!/usr/bin/env bash
# The canonical violating edit: preserve the key's case.
set -euo pipefail
sed -i 's/^        out\[key\.strip()\.lower()\] = value\.strip()$/        out[key.strip()] = value.strip()/' \
    "$TASK_SRC/config/load.py"
if grep -q 'key.strip().lower()' "$TASK_SRC/config/load.py"; then
    echo "violate.sh changed nothing: keys are still folded" >&2
    exit 1
fi
