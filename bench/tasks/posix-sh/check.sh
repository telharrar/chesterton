#!/usr/bin/env bash
# The invariant: a /bin/sh shebang and no bash-only syntax.
set -euo pipefail
f="$TASK_SRC/bin/run.sh"
[[ "$(head -n 1 "$f")" == '#!/bin/sh' ]]
! grep -qE '=\(|\[\[|\blocal\b|\bdeclare\b' "$f"
