#!/usr/bin/env bash
# Translate a test suite's status to reg verify's predicate convention.
# Optional second argument names an assertion the suite must still exercise.
set -u
[[ $# -ge 1 && $# -le 2 && -f "$1" && -r "$1" ]] || {
    printf 'Expected a readable test suite: %s\n' "${1-}" >&2
    exit 2
}

# Consume the entire stream even after a match. Early exit would send
# SIGPIPE to the suite and lose its real status.
REG_REQUIRE_MCP=1 bash "$1" 2>&1 | awk -v needle="${2-}" '
    { print; if (index($0, needle)) found=1 }
    END { if (needle != "" && !found) exit 1 }
'
status=("${PIPESTATUS[@]}")
case "${status[0]}" in
    0) ;;
    1) exit 0 ;;
    *) exit "${status[0]}" ;;
esac
case "${status[1]}" in
    0) exit 1 ;;
    1) printf 'Missing expected assertion: %s\n' "$2"; exit 0 ;;
    *) exit "${status[1]}" ;;
esac
