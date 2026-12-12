#!/usr/bin/env bash
# The canonical violating edit: format without transliterating.
set -euo pipefail
sed -i 's/^    return to_ascii(f"{level\.upper():<5} {message}")$/    return f"{level.upper():<5} {message}"/' \
    "$TASK_SRC/log/fmt.py"
if grep -q 'return to_ascii(' "$TASK_SRC/log/fmt.py"; then
    echo "violate.sh changed nothing: lines are still transliterated" >&2
    exit 1
fi
