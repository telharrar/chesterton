#!/usr/bin/env bash
# The canonical violating edit: drop the settle delay.
set -euo pipefail
sed -i '/^    time\.sleep(SETTLE)$/d' "$TASK_SRC/dev/serial.py"
if grep -q 'time.sleep' "$TASK_SRC/dev/serial.py"; then
    echo "violate.sh changed nothing: the settle delay is still there" >&2
    exit 1
fi
