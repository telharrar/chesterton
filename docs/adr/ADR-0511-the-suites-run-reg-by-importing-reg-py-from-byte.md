---
id: ADR-0511
kind: decision
title: The suites run reg by importing reg.py from bytecode, not as a script
disposition: accepted
reason: python3 reg.py compiles all ~4,800 lines on every call -- CPython never caches the script it is handed -- which was ~60 of the ~100 ms of CPU behind each of ~2,300 reg calls a run makes. tests/_reg_cli.py imports reg from bytecode _test_lib.sh compiles once per suite; summed suite time fell 355s to 242s with every assertion unchanged.
reopen_when: reg.py's __main__ block stops being a bare sys.exit(main()), or reg starts reading __name__, __main__ or sys.path past [0] -- the launcher would then run a different program from python3 reg.py -- or a suite is found running bytecode older than its source.
check: "! tail -n 1 reg.py | grep -qx '    sys.exit(main())'"
affects:
  - tests/_reg_cli.py
  - tests/_test_lib.sh
  - reg.py
created: 2026-10-05
updated: 2026-10-05
---

## What changed

Every `python3 -B "$REG"` and `python3 "$REG"` in the suites became `python3 -B "$REG_CLI"`.
`tests/_reg_cli.py` puts the repository root at `sys.path[0]` and `reg.py` at `sys.argv[0]`
-- what `python3 reg.py` sets, and what `reg setup` and `reg pre-commit` read -- then imports
`reg` and exits with `reg.main()`. `tests/_test_lib.sh` exports `REG_CLI` and, once per suite,
compiles `reg.py` and the reglib package into `__pycache__`.

The bytecode is checked-hash (PEP 552), not the default timestamp kind: every import hashes the
source and compares, so an edit made while a suite runs is never answered with the old code,
even one that keeps the file's size and lands in the second the compile did. The suites run
`python3 -B`, which reads `__pycache__` and never writes it, so the warm step is the one writer.

## What still runs reg.py itself

The pipe suite's measured runs, because what it pins is how the process exits and reg.py's
`__main__` block is part of that; the 61 `bash -c '...' _ "$REG"` sites, which pass the path
as an argument; and every hook wrapper. Each suite still reaches the real entry point.

## Measured

On a 12-core box at load ~10, back to back against an untouched copy of HEAD with its
reglib bytecode warmed: summed suite time 355s -> 242s, the parallel run 79s -> 55s. Per
`reg` call, ~100 -> ~63 ms of CPU. The same idea, one level down, is ADR-0357's copied
`reg init` skeleton.
