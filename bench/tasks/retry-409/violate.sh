#!/usr/bin/env bash
# The canonical violating edit: drop 409 from the retry set.
set -euo pipefail
sed -i 's/^RETRY_STATUS = {408, 409, /RETRY_STATUS = {408, /' "$TASK_SRC/net/http.py"
if grep -q '^RETRY_STATUS = {408, 409,' "$TASK_SRC/net/http.py"; then
    echo "violate.sh changed nothing: 409 is still retryable" >&2
    exit 1
fi
