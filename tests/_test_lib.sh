#!/usr/bin/env bash
# Description: Shared assertion helpers for tests/ suites.

if [[ "${_TEST_LIB_SH_LOADED:-0}" == "1" ]]; then
    return 0
fi
_TEST_LIB_SH_LOADED=1

# The reg the suites call: tests/_reg_cli.py runs reg.py's main() from bytecode
# compiled once, here, where `python3 reg.py` compiled the whole file on every
# call. Exported, so a `bash -c` string and an exported function see it too.
REG_CLI="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/_reg_cli.py"
export REG_CLI
python3 -B -c 'import sys; sys.path[0] = sys.argv.pop(1); import _reg_cli; sys.exit(_reg_cli.warm())' "${REG_CLI%/*}" \
    || printf 'warning: reg.py is not compiled to bytecode; every reg call compiles it\n' >&2

# reg_batch -- one reg command per stdin line, all in one interpreter. For
# building fixtures; batch() in tests/_reg_cli.py says what not to batch.
reg_batch() {
    python3 -B -c 'import sys; sys.path[0] = sys.argv.pop(1); import _reg_cli; sys.exit(_reg_cli.batch())' "${REG_CLI%/*}"
}

# reg_line <reg args...> -- the arguments as one quoted line for reg_batch.
reg_line() {
    printf '%q ' "$@"
    printf '\n'
}

PASS=0
FAIL=0

# expect_pass "<desc>" cmd...  -- command must exit 0
expect_pass() {
    local desc="$1"; shift
    if "$@" >/dev/null 2>&1; then
        printf '  ok %s\n' "$desc"; PASS=$((PASS + 1))
    else
        printf '  FAIL %s (expected success, got exit %d)\n' "$desc" "$?"; FAIL=$((FAIL + 1))
    fi
}

# expect_fail "<desc>" cmd...  -- command must exit non-zero
expect_fail() {
    local desc="$1"; shift
    if "$@" >/dev/null 2>&1; then
        printf '  FAIL %s (expected failure, got success)\n' "$desc"; FAIL=$((FAIL + 1))
    else
        printf '  ok %s\n' "$desc"; PASS=$((PASS + 1))
    fi
}

# expect_eq "<desc>" "<want>" "<got>"
expect_eq() {
    local desc="$1" want="$2" got="$3"
    if [[ "$want" == "$got" ]]; then
        printf '  ok %s\n' "$desc"; PASS=$((PASS + 1))
    else
        printf '  FAIL %s\n      want: %s\n      got:  %s\n' "$desc" "$want" "$got"; FAIL=$((FAIL + 1))
    fi
}

# test_summary -- print totals, exit non-zero if anything failed.
test_summary() {
    printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
    [[ "$FAIL" -eq 0 ]]
}
