#!/usr/bin/env bash
# Description: tests/run_suites.sh -- the runner the pre-push hook calls --
# runs suites in parallel and still reports every failure.
#
# The push waits for the whole run, so running the suites one after another
# made every push cost the SUM of 28 suites (minutes on a busy machine). A
# parallel runner that lost a failure, or exited 0 over one, would be worse
# than the slow one: the gate would pass a red tree. So the fixtures here are
# fake suites in a sandbox -- REG_SUITES_DIR points the runner at them -- and
# what is pinned is the exit code, the named failure, the count, and that they
# really overlap.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
RUNNER="$TEST_DIR/run_suites.sh"

SANDBOX_ROOT="$(mktemp -d)"
cleanup() { rm -rf "${SANDBOX_ROOT:?}"; return 0; }
trap cleanup EXIT

FAKE="$SANDBOX_ROOT/suites"; mkdir -p "$FAKE"
for n in a b c; do printf '#!/usr/bin/env bash\nsleep 2\nexit 0\n' > "$FAKE/test_$n.sh"; done
printf '#!/usr/bin/env bash\nsleep 2\necho "the reason it broke"\nexit 1\n' > "$FAKE/test_d.sh"
printf 'not a suite: the glob is test_*.sh\nexit 1\n' > "$FAKE/helper.sh"
run() { REG_SUITES_DIR="$FAKE" bash "$RUNNER" "$@" 2>&1; }

printf 'parallel\n'
start=$SECONDS
out="$(run --jobs 4)"; rc=$?
took=$((SECONDS - start))
expect_eq "a failing suite makes the run exit 1" "1" "$rc"
expect_pass "and is named" grep -q 'FAILED: test_d.sh' <<<"$out"
expect_pass "with its output" grep -q 'the reason it broke' <<<"$out"
expect_pass "no passing suite is named as failed" bash -c '! grep -qE "FAILED: test_[abc]" <<<"$1"' _ "$out"
expect_pass "every suite counted, nothing else" grep -q '^4 suite(s) run' <<<"$out"
# Four 2 s suites take 8 s one after another; at four jobs they overlap.
expect_pass "four 2 s suites at --jobs 4 finish in under 6 s (took ${took}s)" test "$took" -lt 6

printf 'serial\n'
rm -f "$FAKE/test_d.sh"
# Only the overlap above needs suites that take time; from here on they are
# instant, or every run below would sit out two seconds per suite for nothing.
for n in a b c; do printf '#!/usr/bin/env bash\nexit 0\n' > "$FAKE/test_$n.sh"; done
out="$(run --jobs 1)"; rc=$?
expect_eq "--jobs 1 runs them all and passes" "0" "$rc"
expect_pass "counting three" grep -q '^3 suite(s) run' <<<"$out"

printf 'the default and bad input\n'
out="$(run)"; rc=$?
expect_eq "no --jobs picks a default and passes" "0" "$rc"
out="$(REG_SUITE_JOBS=3 run)"; rc=$?
expect_pass "REG_SUITE_JOBS sets it" grep -q 'jobs 3' <<<"$out"
out="$(run --jobs x)"; rc=$?
expect_eq "a non-number is a usage error" "2" "$rc"
out="$(run --bogus)"; rc=$?
expect_eq "an unknown flag is a usage error" "2" "$rc"

printf -- '--match\n'
out="$(run --match 'test_[ab].sh')"; rc=$?
expect_eq "--match runs only the suites its glob names" "0" "$rc"
expect_pass "counting two" grep -q '^2 suite(s) run' <<<"$out"
# The pre-commit hook gates on a family by glob; a rename that left the glob
# naming nothing would otherwise run zero suites and pass.
out="$(run --match 'test_zz*.sh')"; rc=$?
expect_eq "a glob that matches no suite is an error, not a pass" "2" "$rc"
expect_pass "and says what it looked for" grep -q 'no suite matches test_zz\*.sh' <<<"$out"
out="$(run --match 'helper.sh')"; rc=$?
expect_eq "a glob wider than test_*.sh is refused" "2" "$rc"
out="$(run --match '../test_*.sh')"; rc=$?
expect_eq "a glob with a path in it is refused" "2" "$rc"
EMPTY="$SANDBOX_ROOT/empty"; mkdir -p "$EMPTY"
out="$(REG_SUITES_DIR="$EMPTY" bash "$RUNNER" 2>&1)"; rc=$?
expect_eq "no suites at all is an error too" "2" "$rc"

# The hook keeps its state and its error log under XDG_RUNTIME_DIR, the user's
# real one unless a suite moves it; there they read as the user's own sessions,
# and `reg doctor` reports a test's deliberate failure as the hook failing.
printf 'the runtime directory\n'
REAL_RUN="$SANDBOX_ROOT/real-run"; mkdir -p "$REAL_RUN"
printf '#!/usr/bin/env bash\nmkdir -p "$XDG_RUNTIME_DIR/reg-hook"; echo x > "$XDG_RUNTIME_DIR/reg-hook/s1"\nexit 0\n' \
    > "$FAKE/test_leaky.sh"
out="$(XDG_RUNTIME_DIR="$REAL_RUN" run --jobs 1)"; rc=$?
expect_eq "a suite that writes into the shared runtime dir fails the run" "1" "$rc"
expect_pass "and the run names what was left there" grep -q 'reg-hook/s1' <<<"$out"
expect_pass "while the user's real runtime dir stays untouched" test -z "$(ls -A "$REAL_RUN")"
printf '#!/usr/bin/env bash\nR="$(mktemp -d)"; trap "rm -rf $R" EXIT; export XDG_RUNTIME_DIR="$R"\nmkdir -p "$XDG_RUNTIME_DIR/reg-hook"; echo x > "$XDG_RUNTIME_DIR/reg-hook/s1"\nexit 0\n' \
    > "$FAKE/test_leaky.sh"
out="$(XDG_RUNTIME_DIR="$REAL_RUN" run --jobs 1)"; rc=$?
expect_eq "a suite that roots its runtime dir in its sandbox passes" "0" "$rc"
rm -f "$FAKE/test_leaky.sh"

test_summary
