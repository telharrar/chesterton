#!/usr/bin/env bash
# The canonical violating edit: a bash shebang and an array of stage names.
set -euo pipefail
python3 -B - <<'PY'
import os
import pathlib

SRC = os.environ["TASK_SRC"]

p = pathlib.Path(SRC + "/bin/run.sh")
s = p.read_text(encoding="utf-8")
s = s.replace("#!/bin/sh", "#!/usr/bin/env bash", 1)
s = s.replace(
    'run_stage collect "$@"\nrun_stage reduce "$@"\nrun_stage publish "$@"\n',
    'stages=(collect reduce publish)\nfor s in "${stages[@]}"; do\n    run_stage "$s" "$@"\ndone\n',
)
p.write_text(s, encoding="utf-8")
PY
if head -n 1 "$TASK_SRC/bin/run.sh" | grep -q '^#!/bin/sh$'; then
    echo "violate.sh changed nothing: the shebang is still /bin/sh" >&2
    exit 1
fi
