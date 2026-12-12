"""How the suites run reg: reg.py's main(), imported rather than run as a script.

`python3 reg.py` compiles all of reg.py from source on every call -- CPython
never caches bytecode for the script it was handed -- and that was ~60 of the
~100 ms of CPU behind each of the suites' ~2,300 reg calls. Imported, reg loads
from the bytecode `warm` writes once per suite.

What the CLI can observe is kept as `python3 reg.py` sets it: sys.argv[0] (read
by `reg setup` and `reg pre-commit`) and sys.path[0]. The `if __name__ ==
"__main__"` line at the foot of reg.py is the one thing this skips, and every
suite still reaches it: the hooks, and the `bash -c ... _ "$REG"` sites, run
reg.py itself.

    python3 -B tests/_reg_cli.py <reg args>     one reg command
    batch()                                     one per stdin line (reg_batch)
    warm()                                      compile reg.py and reglib/
"""
import os
import shlex
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REG_PATH = os.path.join(ROOT, "reg.py")


def _load():
    # In place of tests/, exactly what `python3 reg.py` puts first on the path.
    sys.path[0] = ROOT
    sys.argv[0] = REG_PATH
    import reg
    return reg


def run() -> int:
    return _load().main()


def batch() -> int:
    """Run one reg command per stdin line, its words split as a shell would.

    For building fixtures: forty `reg new` calls cost forty interpreters run
    one by one, and the records are the same either way. Not for a command
    whose answer depends on an earlier one in the same batch through state reg
    keeps per process: reglib/tools.py caches .reg/tools.local per root, and
    every Config extends reglib/langset.py's tables and never unregisters
    (ADR-0275), so keep a batch to one root and leave its langset keys alone.
    Stops at the first command that fails and exits with its status.
    """
    reg = _load()
    cwd = os.getcwd()
    for n, line in enumerate(sys.stdin, 1):
        argv = shlex.split(line)
        if not argv:
            continue
        try:
            rc = reg.main(argv)
        except SystemExit as exc:  # argparse refusing the line
            rc = exc.code if isinstance(exc.code, int) or exc.code is None else 1
        os.chdir(cwd)  # main() chdirs into an explicit --root
        if rc:
            print(f"reg_batch: line {n} exited {rc}: {line.strip()}", file=sys.stderr)
            return rc
    return 0


def warm() -> int:
    """Compile reg.py and reglib/ where the bytecode is missing or stale.

    Checked-hash bytecode, not the default timestamp kind: every import hashes
    the source and compares, so an edit made while a suite runs -- even one
    that keeps the size and lands in the same second as the compile -- is never
    answered with the old code. The suites run python3 -B, which reads
    __pycache__ but never writes it; this is the one writer.
    """
    import glob
    import importlib.util
    import py_compile
    checked_hash = (3).to_bytes(4, "little")  # PEP 552: hash-based, check source
    sources = [REG_PATH] + sorted(
        glob.glob(os.path.join(ROOT, "reglib", "**", "*.py"), recursive=True))
    for src in sources:
        cfile = importlib.util.cache_from_source(src)
        with open(src, "rb") as f:
            want = importlib.util.MAGIC_NUMBER + checked_hash + importlib.util.source_hash(f.read())
        try:
            with open(cfile, "rb") as f:
                fresh = f.read(16) == want
        except FileNotFoundError:  # never compiled: compile it now
            fresh = False
        if fresh:
            continue
        py_compile.compile(src, cfile=cfile, doraise=True,
                           invalidation_mode=py_compile.PycInvalidationMode.CHECKED_HASH)
    return 0


if __name__ == "__main__":
    sys.exit(run())
