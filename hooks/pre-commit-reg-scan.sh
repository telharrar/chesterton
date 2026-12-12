#!/usr/bin/env bash
# Description: pre-commit ADVISORY pass for Class 2 heuristics -- fallback-shaped
# code in the files being committed. Reports a count and always exits 0.
#
# It must never block, and that is not timidity. The heuristics' false-positive
# rate is irreducible: whether a `2>/dev/null` hides a real failure or correctly
# silences a liveness probe is intent, and intent is not in the text. A gate that
# is wrong even occasionally teaches a suppression comment, suppression becomes
# reflex, and the check then reports zero forever with nobody noticing it stopped
# working. A count that trends the wrong way is weaker pressure than a gate, and
# it is the strongest pressure that does not decay.
#
# Class 1 (structural, zero-FP) blocks instead -- see pre-commit-reg-lint.sh,
# which is also the one that exits 1 when it cannot find the CLI. This one does
# not: an advisory pass that fails the commit because it could not run is a
# blocking pass with extra steps.
#
# SHIPPED WITH THE CLI -- see pre-commit-reg-lint.sh for the resolution order, and
# for why the CLI beside this hook outranks one on PATH in a consuming repo as
# much as in an install.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

_reg_bin() {
    local c
    [[ -n "${REG_BIN:-}" && -f "$REG_BIN" ]] && { printf '%s' "$REG_BIN"; return 0; }
    c="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/reg.py"
    [[ -f "$c" ]] && { printf '%s' "$c"; return 0; }
    c="$(command -v reg 2>/dev/null || true)"
    [[ -n "$c" && -x "$c" ]] && { printf '%s' "$c"; return 0; }
    return 1
}

# Run the resolved CLI. A `.py` file goes through `python3 -B`, which keeps
# __pycache__ out of the tree being checked. Anything else -- a pipx console
# script, a shell wrapper, a `reg` symlink to reg.py -- is a program in its own
# right, and handing it to python3 parses it as Python: a wrapper fails with a
# SyntaxError the hook reports as a registry failure (TODO-0439). So it runs
# directly, with PYTHONDONTWRITEBYTECODE=1 standing in for -B. Kept identical
# across the three hooks, with the resolver above (TODO-0354).
_reg() {
    case "$REG" in
        *.py) python3 -B "$REG" "$@" ;;
        *)    PYTHONDONTWRITEBYTECODE=1 "$REG" "$@" ;;
    esac
}

# Every early exit is 0.
[[ -f ".reg/config" ]] || exit 0
[[ $# -gt 0 ]]         || exit 0
REG="$(_reg_bin)"      || REG=""

# A set-but-nonexistent REG_BIN BLOCKS in the lint hook -- an explicit override
# that cannot be honoured is a fault there. It cannot block here: an advisory
# pass that fails the commit because it could not run is a blocking pass with
# extra steps. So the exit code is unchanged and the operator is told instead,
# on stderr, which path was ignored and what ran in its place. Silence was the
# defect: the operator named a CLI, a different one answered, and the output
# was byte-identical to the honoured case.
if [[ -n "${REG_BIN:-}" && ! -f "$REG_BIN" ]]; then
    printf 'reg-scan: REG_BIN=%s is not a file; scanning with %s instead.\n' \
        "$REG_BIN" "${REG:-no reg CLI found -- skipping}" >&2
fi
[[ -n "$REG" ]] || exit 0

# -q so a clean set of files says nothing at all: the common case must be silent,
# or the noise trains people to scroll past the run in which it is not clean.
#
# --diff HEAD so the report is what THIS commit added. pre-commit passes whole
# files, and touching a file with forty old sites used to report forty on every
# commit that touched it -- output that never changes is output nobody reads
# (TODO-0434). The older sites are counted in the same line, not dropped. With
# no HEAD yet (the first commit) every line is new, so the plain scan is exact.
DIFF=()
git rev-parse --verify -q HEAD >/dev/null 2>&1 && DIFF=(--diff HEAD)
_reg scan -q "${DIFF[@]}" "$@" || true
exit 0
