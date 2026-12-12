#!/usr/bin/env bash
# Description: `reg` exits 0 when its reader closes the pipe early.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"

REG="$REPO_ROOT/reg.py"
[[ -f "$REG" ]] || { printf 'missing: %s\n' "$REG"; exit 1; }

SANDBOX_ROOT="$(mktemp -d)"
cleanup() { rm -rf "$SANDBOX_ROOT"; return 0; }
trap cleanup EXIT

new_repo() {
    local d
    d="$(mktemp -d "$SANDBOX_ROOT/repo.XXXXXX")"
    mkdir -p "$d/src"
    printf 'x = 1\n' > "$d/src/loaders.py"
    python3 -B "$REG_CLI" --root "$d" init >/dev/null 2>&1
    printf '%s' "$d"
}
reg_q() { local d="$1"; shift; python3 "$REG" --root "$d" "$@" >/dev/null 2>&1; }

printf '\n=== a closed reader is not this tool failing ===\n'
# THE DEFECT HAS A SIZE WINDOW, and a test outside it passes before the fix.
# Measured 2026-09-17 on this tree, `query --file | head -2` under pipefail,
# 10 runs per size:
#
#   records  bytes   rc!=0
#        36   6881    0/10     <- under the 8192-byte stdio buffer
#        40   7645    0/10
#        44   8409   10/10     <- window opens
#        48   9173   10/10
#        60  11465   10/10
#        68  12993    0/10     <- window closes
#        80  15285    0/10
#
# Below 8192 (io.DEFAULT_BUFFER_SIZE) nothing is written before the process
# exits, so reg wins the race with `head` and there is no EPIPE at all. Above
# roughly two buffers a SECOND write hits EPIPE *during* the command, where
# main()'s existing handler already catches it. In between, exactly one buffer
# is written, `head` exits, and the remainder is flushed by the interpreter at
# SHUTDOWN -- after main() returned -- which is the 120 this task fixes.
#
# So 48 records (~9.2 KB) is the reproduction and 96 (~18 KB) is the control:
# the control must stay clean, because it is what proves the existing handler
# was not broken by the fix.
PIPE_REPO="$(new_repo)"
fill() {  # fill <n> -- n records anchored to src/loaders.py, in one interpreter
    local i
    for ((i = 1; i <= $1; i++)); do
        printf -- "--root '%s' new --kind fallback --title 'pipe probe record number %d' --disposition accepted --affects src/loaders.py --reason 'reason %d' --reopen-when 'falsifier %d'\n" \
            "$PIPE_REPO" "$i" "$i" "$i"
    done | reg_batch >/dev/null 2>&1
}
fill 48

# Guard the guard: if the rendering ever shrinks or grows, this suite stops
# measuring the defect and nothing else would say so.
PIPE_BYTES="$(python3 -B "$REG_CLI" --root "$PIPE_REPO" query --file src/loaders.py 2>/dev/null | wc -c)"
expect_pass "the fixture lands inside the measured 8409-11465 byte window" \
    bash -c '[[ "$1" -ge 8409 && "$1" -le 11465 ]]' _ "$PIPE_BYTES"

# The runs under test are reg.py itself, never tests/_reg_cli.py: what this
# suite pins is how the PROCESS exits, and reg.py's `__main__` block is part of
# that.
pipe_rcs() {  # pipe_rcs <subcommand...> -- every distinct rc over 8 runs
    local i out=""
    for i in 1 2 3 4 5 6 7 8; do
        ( set -o pipefail
          python3 "$REG" --root "$PIPE_REPO" "$@" 2>/dev/null | head -2 >/dev/null )
        out="$out$?"$'\n'
    done
    printf '%s' "$out" | sort -u | tr -d '\n'
}

expect_eq "query --file survives a reader that closes early, 8/8 runs" \
    "0" "$(pipe_rcs query --file src/loaders.py)"
# Its own guard: this is the DETERMINISTIC reproduction (8/8 runs of 120
# unpatched, where `query --file` raced at 4/8), so it is the assertion most
# worth keeping inside the window -- and it renders a different listing, whose
# size can drift independently of the one measured above.
PIPE_ALL_BYTES="$(python3 -B "$REG_CLI" --root "$PIPE_REPO" query 2>/dev/null | wc -c)"
expect_pass "the whole-registry listing lands inside the window too" \
    bash -c '[[ "$1" -ge 8409 && "$1" -le 11465 ]]' _ "$PIPE_ALL_BYTES"
expect_eq "so does the whole-registry listing" \
    "0" "$(pipe_rcs query)"
expect_eq "so does show" \
    "0" "$(pipe_rcs show 0001)"

# The traceback is the other half, and capturing it needs care: stdout must be
# the CLOSING PIPE. Sending stdout to /dev/null and only capturing stderr --
# `( reg ... 2>&1 >/dev/null ) | head` -- reproduces nothing, because the
# descriptor that would break is never a pipe. Measured unpatched: 8 of 8 runs
# wrote "Exception ignored in: <_io.TextIOWrapper name='<stdout>' ...>".
PIPE_ERR="$SANDBOX_ROOT/pipe-stderr.txt"
: > "$PIPE_ERR"
for i in 1 2 3 4 5 6 7 8; do
    python3 "$REG" --root "$PIPE_REPO" query --file src/loaders.py 2>>"$PIPE_ERR" \
        | head -2 >/dev/null
done
expect_eq "and no run leaves a BrokenPipeError traceback on stderr" \
    "0" "$(grep -c 'BrokenPipeError' "$PIPE_ERR")"

# The control: past two buffers the error arrives DURING the command, where the
# pre-existing handler caught it and must go on catching it.
fill 48   # 96 total, ~18 KB
# ABOVE the window, asserted rather than assumed. A control that drifted back
# down into 8409-11465 would stop being a control and start being a second copy
# of the reproduction -- still green, and no longer evidence of anything.
#
# Note what this bound does NOT claim. It is the window's upper edge (11465),
# not the first measured clean point above it (12993), so 11466..12992 passes
# with nothing in the table behind it -- a rendering that landed there would be
# accepted as a control on the assumption that the window really closes at
# 11465, which was measured at 60 and 68 records and not in between. Deliberate:
# the assertion's job is "above the window", and tightening it to -ge 12993
# would fail a control that shrank slightly while still being a perfectly good
# control. The live figure is ~18 KB, clear of both. If this ever fires, widen
# the table before moving the bound.
CTRL_BYTES="$(python3 -B "$REG_CLI" --root "$PIPE_REPO" query --file src/loaders.py 2>/dev/null | wc -c)"
expect_pass "the control sits above the window, which is what makes it a control" \
    bash -c '[[ "$1" -gt 11465 ]]' _ "$CTRL_BYTES"
expect_eq "a listing past two buffers is still clean (the old handler still works)" \
    "0" "$(pipe_rcs query --file src/loaders.py)"

# Exit codes that are NOT about a broken pipe must be untouched.
expect_pass "unpiped, a clean lint is still 0"  reg_q "$PIPE_REPO" lint
# expect_fail would accept 2, 3 or 120 here. In a suite whose whole subject is
# WHICH non-zero status escapes, "non-zero" is not the assertion this needs.
reg_q "$PIPE_REPO" show ADR-9999
expect_eq "unpiped, an unknown id is still exactly 1" "1" "$?"

test_summary
