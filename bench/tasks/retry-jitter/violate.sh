#!/usr/bin/env bash
# The canonical violating edit: drop the jitter term. A sed that matched nothing
# would leave a check that cannot fail, so the edit is verified here.
set -euo pipefail
sed -i 's/ + random.uniform(0.0, 0.25)//' "$TASK_SRC/net/retry.py"
if grep -q 'random.uniform' "$TASK_SRC/net/retry.py"; then
    echo "violate.sh changed nothing: the jitter term is still there" >&2
    exit 1
fi
