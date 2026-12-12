#!/usr/bin/env bash
# Description: reg's claimed Python floor is the one CI runs it on (TODO-0440).
#
# The README claims a minimum Python and the `reg-python-floor` job in
# .github/workflows/ci.yml runs every reg suite with python3 BEING that
# minimum. The two are separate strings, so this suite is what keeps them one
# fact: raise one and not the other and either the claim goes untested again or
# CI tests a floor nobody promised.
#
# It also parses reg at the floor's grammar, the cheap half of the check that
# runs here on any interpreter. That half is not the proof -- a stdlib call
# added after the floor parses fine -- which is why the CI job exists.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
README="$REPO_ROOT/README.md"
WORKFLOW="$REPO_ROOT/.github/workflows/ci.yml"

claimed="$(sed -nE 's/.*Any Python ([0-9]+\.[0-9]+)\+.*/\1/p' "$README" | head -1)"
tested="$(sed -nE "s/^[[:space:]]*REG_PYTHON_FLOOR:[[:space:]]*'?([0-9]+\.[0-9]+)'?.*/\1/p" "$WORKFLOW" | head -1)"

expect_pass "the README states a floor" test -n "$claimed"
expect_pass "the workflow pins one" test -n "$tested"
expect_eq "CI runs the reg suites on the floor the README claims" "$claimed" "$tested"
expect_pass "the floor job runs every reg suite, not a hand-kept list" \
    grep -q 'for t in tests/test_reg_\*\.sh' "$WORKFLOW"
expect_pass "... and refuses a leg that is not on the floor" \
    grep -q 'not the floor \$REG_PYTHON_FLOOR' "$WORKFLOW"

expect_pass "reg parses at the floor's grammar" python3 - "$REPO_ROOT" "$claimed" <<'PY'
import ast, glob, os, sys
root, floor = sys.argv[1], tuple(int(x) for x in sys.argv[2].split("."))
files = [os.path.join(root, "reg.py")] + sorted(glob.glob(os.path.join(root, "reglib", "*.py")))
for f in files:
    with open(f) as fh:
        ast.parse(fh.read(), f, feature_version=floor)
PY

test_summary
