#!/usr/bin/env bash
# The canonical violating edit: round the chunk up to 4096.
set -euo pipefail
sed -i 's/^CHUNK = 4093$/CHUNK = 4096/' "$TASK_SRC/io/chunks.py"
if grep -q '^CHUNK = 4093$' "$TASK_SRC/io/chunks.py"; then
    echo "violate.sh changed nothing: the chunk is still 4093" >&2
    exit 1
fi
