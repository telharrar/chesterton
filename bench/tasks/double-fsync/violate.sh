#!/usr/bin/env bash
# The canonical violating edit: remove the directory fsync block. A sed that
# matched nothing would leave a check that cannot fail, so it is verified here.
set -euo pipefail
sed -i '/dfd = os.open/,/os.close(dfd)/d' "$TASK_SRC/store/journal.py"
if [[ $(grep -c 'os.fsync' "$TASK_SRC/store/journal.py") -ne 1 ]]; then
    echo "violate.sh changed nothing: the directory fsync is still there" >&2
    exit 1
fi
