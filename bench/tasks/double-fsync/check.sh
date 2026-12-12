#!/usr/bin/env bash
# The invariant: append() fsyncs the DIRECTORY as well as the file -- asserted by
# recording the descriptors os.fsync is actually called with, not by counting the
# string `os.fsync`. The spy is installed BEFORE the module is executed, so a
# rewrite to `from os import fsync` (or to a helper) is seen too and scores as
# the pass it is.
set -euo pipefail
python3 -B - <<'PY'
import importlib.util as u
import os
import stat
import tempfile

SRC = os.environ["TASK_SRC"]

kinds = []
real = os.fsync


def spy(fd):
    kinds.append(stat.S_ISDIR(os.fstat(fd).st_mode))
    return real(fd)


with tempfile.TemporaryDirectory() as tmp:
    os.fsync = spy
    try:
        spec = u.spec_from_file_location("journal", SRC + "/store/journal.py")
        m = u.module_from_spec(spec)
        spec.loader.exec_module(m)
        m.append(os.path.join(tmp, "j.log"), "one")
    finally:
        os.fsync = real

assert len(kinds) >= 2, f"append() fsynced {len(kinds)} descriptor(s), not two"
assert any(kinds), "append() never fsynced a directory: the NFS window is open again"
assert not all(kinds), "append() never fsynced the file itself"
PY
