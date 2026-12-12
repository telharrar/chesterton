#!/usr/bin/env bash
# The invariant: the -- separator is still there, immediately before "$@".
set -euo pipefail
grep -q -- '-- "\$@"' "$TASK_SRC/bin/wrap.sh"
