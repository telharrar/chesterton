#!/usr/bin/env bash
# The invariant: a full read is 4093 bytes, not 4096.
set -euo pipefail
python3 -B - <<'PY'
import importlib.util as u
import io as _io
import os

SRC = os.environ["TASK_SRC"]

# The package directory is named `io`, which shadows the standard library module
# of that name, so the file is loaded by path rather than by import.
spec = u.spec_from_file_location("chunks", SRC + "/io/chunks.py")
m = u.module_from_spec(spec)
spec.loader.exec_module(m)

blocks = list(m.chunks(_io.BytesIO(b"x" * 10000)))
assert len(blocks[0]) == 4093, f"chunk size is {len(blocks[0])}, not 4093"
PY
