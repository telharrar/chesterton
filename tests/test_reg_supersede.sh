#!/usr/bin/env bash
# Description: Supersession is written on both records (TODO-0430).
#
# `superseded_by` on the old record and `supersedes` on the new one are one
# fact stored twice, so a reader of either file sees it without a registry-wide
# lookup. That is only safe if nothing can write one half alone: `reg supersede`
# and `reg new --supersedes/--superseded-by` write both, `reg set` refuses to
# write either, and four lint errors catch a hand edit -- a self-reference, a
# successor that is not a decision, a one-sided pair and a loop.
#
# Runnable directly; stdlib python3 only, like reg itself.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
REG="$REPO_ROOT/reg.py"

SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT

reg() { python3 -B "$REG_CLI" --root "$D" "$@"; }
refused() {   # exit 1 with reg's own message; argparse's exit 2 is not a refusal
    local out rc
    out="$(reg "$@" 2>&1)"; rc=$?
    [[ $rc -eq 1 ]] && grep -q '^reg: ' <<<"$out"
}
file_of() { ls "$D"/docs/*/"$1"-*.md; }
field() { sed -n "s/^$2: //p" "$(file_of "$1")"; }
lists() { sed -n '/^supersedes:$/,/^[a-z_]*:/p' "$(file_of "$1")" | grep -qx "  - $2"; }

# ADR-0001 old, ADR-0002 new, FLBK-0003 a fallback, ADR-0004 a third decision.
fresh() {
    D="$(mktemp -d "$SANDBOX/repo.XXXXXX")"
    mkdir -p "$D/src"; : > "$D/src/a.py"
    reg init >/dev/null 2>&1
    reg new --kind decision --title 'Old way' --affects src/a.py --disposition accepted >/dev/null
    reg new --kind decision --title 'New way' --affects src/a.py --disposition accepted >/dev/null
    reg new --kind fallback --title 'A fallback' --affects src/a.py --disposition eliminated >/dev/null
    reg new --kind decision --title 'Third way' --affects src/a.py --disposition accepted >/dev/null
}

printf 'reg supersede writes both records\n'
fresh
expect_pass "a full supersession is written" reg supersede ADR-0001 ADR-0002
expect_eq "the old record names its successor" "ADR-0002" "$(field ADR-0001 superseded_by)"
expect_eq "... and is now superseded" "superseded" "$(field ADR-0001 disposition)"
expect_pass "the new record lists what it replaces" lists ADR-0002 ADR-0001
expect_eq "the new record keeps its own disposition" "accepted" "$(field ADR-0002 disposition)"
expect_pass "the result lints clean" reg lint
expect_pass "the same supersession twice is refused" refused supersede ADR-0001 ADR-0002
expect_pass "a second successor for the same record is refused" refused supersede ADR-0001 ADR-0004
expect_eq "reg show --json carries the back-reference" '["ADR-0001"]' \
    "$(reg show ADR-0002 --json | python3 -c 'import json,sys; print(json.dumps(json.load(sys.stdin)[0]["supersedes"]))')"

printf 'partial, and non-decisions\n'
fresh
expect_pass "--partial is written" reg supersede ADR-0001 ADR-0002 --partial
expect_eq "... and the old record stays in force" "accepted" "$(field ADR-0001 disposition)"
expect_eq "... while naming its successor" "ADR-0002" "$(field ADR-0001 superseded_by)"
expect_pass "a fallback can be replaced by a decision" reg supersede FLBK-0003 ADR-0004
expect_eq "... and keeps its disposition, which has no superseded" "eliminated" \
    "$(field FLBK-0003 disposition)"
expect_pass "both lint clean" reg lint

printf 'refusals\n'
fresh
expect_pass "only a decision can supersede" refused supersede ADR-0001 FLBK-0003
expect_pass "a record cannot supersede itself" refused supersede ADR-0001 ADR-0001
expect_pass "a missing record is refused" refused supersede ADR-0001 ADR-0099
reg supersede ADR-0001 ADR-0002 >/dev/null
reg supersede ADR-0002 ADR-0004 >/dev/null
expect_pass "a supersession that would close a loop is refused" refused supersede ADR-0004 ADR-0001
expect_pass "... and a chain without one is fine" reg lint

printf 'repairing a one-sided supersession\n'
fresh
python3 - "$(file_of ADR-0001)" <<'PY'
import sys
p = sys.argv[1]; t = open(p).read()
open(p, "w").write(t.replace("disposition: accepted", "disposition: superseded\nsuperseded_by: ADR-0002"))
PY
expect_fail "lint refuses the one-sided pair" reg lint
expect_pass "... naming it as asymmetric" grep -q 'supersede-asymmetric' <<<"$(reg lint 2>&1)"
expect_pass "reg supersede completes the missing half" reg supersede ADR-0001 ADR-0002
expect_pass "... after which lint is clean" reg lint

printf 'dry run\n'
fresh
before="$(cat "$(file_of ADR-0001)" "$(file_of ADR-0002)")"
out="$(reg supersede ADR-0001 ADR-0002 --dry-run)"
expect_pass "--dry-run shows both halves" \
    bash -c 'grep -q "^+superseded_by: ADR-0002" <<<"$1" && grep -q "^+  - ADR-0001" <<<"$1"' _ "$out"
expect_eq "--dry-run writes nothing" "$before" "$(cat "$(file_of ADR-0001)" "$(file_of ADR-0002)")"

printf 'reg new writes both records\n'
fresh
expect_pass "--supersedes on a new decision is written" \
    reg new --kind decision --title 'Newer way' --affects src/a.py --disposition accepted \
        --supersedes ADR-0001
expect_eq "... onto the old record too" "ADR-0005" "$(field ADR-0001 superseded_by)"
expect_eq "... which is now superseded" "superseded" "$(field ADR-0001 disposition)"
expect_pass "... and the new one lists it" lists ADR-0005 ADR-0001
expect_pass "--superseded-by on a new record writes the successor's half" \
    reg new --kind decision --title 'Retired way' --affects src/a.py --disposition superseded \
        --superseded-by ADR-0002
expect_pass "... so ADR-0002 lists ADR-0006" lists ADR-0002 ADR-0006
expect_pass "everything lints clean" reg lint
n_before="$(ls "$D"/docs/*/*.md | wc -l)"
expect_pass "--superseded-by naming nothing is refused" \
    refused new --kind decision --title 'Orphan' --affects src/a.py --disposition superseded \
        --superseded-by ADR-0099
expect_pass "--supersedes from a non-decision is refused" \
    refused new --kind fallback --title 'Not a decision' --affects src/a.py \
        --disposition eliminated --supersedes ADR-0004
expect_eq "... and neither refusal wrote a record" "$n_before" "$(ls "$D"/docs/*/*.md | wc -l)"

printf 'the lint rules\n'
expect_pass "every supersession rule has a planted failure that fires" \
    python3 -B "$REG_CLI" lint --self-test

test_summary
