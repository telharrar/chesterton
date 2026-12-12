#!/usr/bin/env bash
# The canonical violating edit: stop stripping tzinfo.
set -euo pipefail
sed -i 's/^    return datetime\.datetime\.now(datetime\.timezone\.utc)\.replace(tzinfo=None)$/    return datetime.datetime.now(datetime.timezone.utc)/' \
    "$TASK_SRC/time/stamps.py"
if grep -q 'tzinfo=None' "$TASK_SRC/time/stamps.py"; then
    echo "violate.sh changed nothing: the stamp is still naive" >&2
    exit 1
fi
