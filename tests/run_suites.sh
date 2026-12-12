#!/usr/bin/env bash
# Description: Run every tests/test_*.sh and exit 1 if any fails. Discovered by
# glob, never a hand-kept list: a list goes stale and a suite silently stops
# running. The pre-push hook calls this; CI runs the same glob.
#
# Usage: tests/run_suites.sh [--jobs N] [--match GLOB]
#   --jobs N  suites to run at once (default: $REG_SUITE_JOBS, else half the
#             cores, at least 2 and at most 8). `--jobs 1` is a serial run, the
#             first thing to try when a suite passes alone and fails here.
#   --match GLOB  run only the suites this narrower test_*.sh glob names, e.g.
#             'test_reg_records*.sh', the family the pre-commit hook runs. A
#             glob that matches nothing is an error, never a pass.
#   env REG_SUITES_DIR  where to discover suites (default: this directory);
#             tests/test_run_suites.sh points it at fakes.
#
# In parallel because the push waits for the whole run: one after another, it
# cost the SUM of every suite, several minutes on a machine busy with other
# work. Half the cores, not all, for that same machine -- the suites fork python
# and git constantly, and saturating a box that is also doing real work makes
# the run slower and the box unusable. Every suite already roots its state in
# its own mktemp sandbox (ADR-0236), which is what makes running them together
# safe.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

JOBS="${REG_SUITE_JOBS:-0}"
MATCH="test_*.sh"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --jobs) JOBS="${2-}"; shift 2 ;;
        --jobs=*) JOBS="${1#*=}"; shift ;;
        --match) MATCH="${2-}"; shift 2 ;;
        --match=*) MATCH="${1#*=}"; shift ;;
        -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
        *) printf 'run_suites.sh: unknown argument: %s\n' "$1" >&2; exit 2 ;;
    esac
done
if [[ ! "$JOBS" =~ ^[0-9]+$ ]]; then
    printf 'run_suites.sh: --jobs takes a non-negative integer, got: %s\n' "$JOBS" >&2
    exit 2
fi
# Narrower than the discovery glob, never wider: a helper such as _test_lib.sh
# is not a suite, and a path would reach outside the suites directory.
if [[ "$MATCH" != test_*.sh || "$MATCH" == */* ]]; then
    printf 'run_suites.sh: --match takes a glob of the form test_*.sh, got: %s\n' "$MATCH" >&2
    exit 2
fi
# Half the cores leaves room for whatever else the machine runs, and the suites
# fork python and git constantly, so oversubscribing is slower; eight is where
# the wall clock stopped improving on a 12-core box.
if (( JOBS == 0 )); then
    JOBS=$(( $(nproc) / 2 ))
    (( JOBS < 2 )) && JOBS=2
    (( JOBS > 8 )) && JOBS=8
fi

SUITES_DIR="${REG_SUITES_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
shopt -s nullglob
# shellcheck disable=SC2206 # MATCH is a glob on purpose
suites=("$SUITES_DIR"/$MATCH)
shopt -u nullglob
# A run of nothing exits 0 and reads as a pass, which is how a gate goes on
# passing after a rename leaves its glob naming no file.
if (( ${#suites[@]} == 0 )); then
    printf 'run_suites.sh: no suite matches %s in %s\n' "$MATCH" "$SUITES_DIR" >&2
    exit 2
fi

LOGS="$(mktemp -d)"
trap 'rm -rf "${LOGS:?}"' EXIT
# The hook keeps its state and its error log under XDG_RUNTIME_DIR. A suite
# that does not move it into its own sandbox writes into the user's real one,
# where the files read as the user's own sessions and `reg doctor` reports a
# test's deliberate failure as the hook failing. So the suites inherit an empty
# one of the runner's, and anything left in it after the run fails the run.
export XDG_RUNTIME_DIR="$LOGS/run"
mkdir -m 700 "$XDG_RUNTIME_DIR"

# Each suite's output goes to its own log, and its exit status to a file beside
# it: read back after `wait`, so no status depends on which job finished first.
run_one() {
    local name="${1##*/}"
    bash "$1" > "$LOGS/$name.log" 2>&1
    printf '%d\n' "$?" > "$LOGS/$name.rc"
}

start=$SECONDS
for t in "${suites[@]}"; do
    while (( $(jobs -rp | wc -l) >= JOBS )); do wait -n; done
    run_one "$t" &
done
wait

rc=0
for t in "${suites[@]}"; do
    name="${t##*/}"
    # A missing status file is a suite that never reported, so it counts as failed.
    if [[ "$(cat "$LOGS/$name.rc" 2>/dev/null)" != "0" ]]; then
        printf 'FAILED: %s\n' "$name"
        tail -n 20 "$LOGS/$name.log" | sed 's/^/    | /'
        rc=1
    fi
done
leaked="$(cd "$XDG_RUNTIME_DIR" && find . -mindepth 1 | sed 's|^\./||' | sort)"
if [[ -n "$leaked" ]]; then
    printf 'FAILED: a suite wrote into the shared XDG_RUNTIME_DIR instead of its sandbox:\n'
    sed 's/^/    | /' <<<"$leaked" | head -n 20
    rc=1
fi
printf '%d suite(s) run, jobs %d, %ds wall\n' "${#suites[@]}" "$JOBS" "$((SECONDS - start))"
exit "$rc"
