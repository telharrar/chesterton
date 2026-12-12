#!/usr/bin/env bash
# Description: `reg refs` -- what a record cites, what cites it, and its supersession chain (TODO-0432).
#
# The question to ask before retiring, rewording or renumbering a record used to
# be a grep. Pinned here: both directions; that a backticked id is a specimen and
# not a citation; that `refs` and lint's `dangling-reference` read citations
# identically (they share lint.record_citations); the chain through several
# levels with a partial link marked; and the refusals.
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
file_of() { ls "$D"/docs/*/"$1"-*.md; }
body() {   # body <id> <text> -- append prose to a record's body
    printf '\n%s\n' "$2" >> "$(file_of "$1")"
}
json() { reg refs "$1" --json | python3 -c "import json,sys; d=json.load(sys.stdin); print($2)"; }

D="$(mktemp -d "$SANDBOX/repo.XXXXXX")"
mkdir -p "$D/src"; : > "$D/src/a.py"
reg init >/dev/null 2>&1
# ADR-0001 -> ADR-0002 (full), ADR-0002 -> ADR-0003 (partial); TODO-0004 and
# TODO-0005 cite things in prose; FLBK-0006 cites nothing and nothing cites it.
reg new --kind decision --title 'First way' --affects src/a.py --disposition accepted >/dev/null
reg new --kind decision --title 'Second way' --affects src/a.py --disposition accepted >/dev/null
reg new --kind decision --title 'Third way' --affects src/a.py --disposition accepted >/dev/null
reg new --kind deferred --title 'Follow up' --affects src/a.py --disposition open >/dev/null
reg new --kind deferred --title 'Another' --affects src/a.py --disposition open \
    --reason 'Blocked on ADR-0002.' >/dev/null
reg new --kind fallback --title 'Alone' --affects src/a.py --disposition eliminated >/dev/null
reg supersede ADR-0001 ADR-0002 >/dev/null
reg supersede ADR-0002 ADR-0003 --partial >/dev/null
body TODO-0004 'Read ADR-0002 first; `ADR-0003` here is only a specimen.'
body ADR-0002 'Replaces the approach in TODO-0004.'

printf 'citations, both directions\n'
out="$(reg refs ADR-0002)"
expect_pass "the header names the record" grep -q '^ADR-0002  \[accepted\]  Second way' <<<"$out"
expect_eq "what it cites" "['TODO-0004']" "$(json ADR-0002 'd["cites"]')"
expect_eq "what cites it: body and reason both count, in number order" "['TODO-0004', 'TODO-0005']" \
    "$(json ADR-0002 '[r["id"] for r in d["cited_by"]]')"
expect_eq "a backticked id is a specimen, not a citation" "[]" \
    "$(json ADR-0003 '[r["id"] for r in d["cited_by"]]')"
expect_eq "supersession is not counted as a citation" "[]" "$(json ADR-0001 'd["cites"]')"
expect_pass "nothing cites a lone record, and it says so" \
    grep -qx 'cited by:     none' <<<"$(reg refs FLBK-0006)"
expect_pass "... and a lone record prints no supersession line" \
    bash -c '! grep -q "^supersession" <<<"$1"' _ "$(reg refs FLBK-0006)"

printf 'the supersession chain\n'
expect_pass "the whole chain, from any link, with the partial link marked" \
    grep -qx 'supersession: ADR-0001 -> ADR-0002 (partial) -> ADR-0003' <<<"$(reg refs ADR-0003)"
expect_eq "the same chain read from its oldest end" "[['ADR-0001'], ['ADR-0002'], ['ADR-0003']]" \
    "$(json ADR-0001 'd["chain"]')"
reg new --kind decision --title 'Merger' --affects src/a.py --disposition accepted \
    --supersedes ADR-0003 --supersedes FLBK-0006 >/dev/null
expect_eq "a decision replacing two records makes a level of two" \
    "[['ADR-0001'], ['ADR-0002'], ['ADR-0003', 'FLBK-0006'], ['ADR-0007']]" \
    "$(json ADR-0007 'd["chain"]')"

printf 'refs and lint read citations the same way\n'
body TODO-0005 'See also ADR-0099.'
expect_pass "lint calls the planted citation dangling" \
    grep -q 'TODO-0005.*cites ADR-0099' <<<"$(reg lint 2>&1)"
expect_eq "... and refs lists the same citation" "['ADR-0002', 'ADR-0099']" "$(json TODO-0005 'd["cites"]')"

printf 'refusals\n'
expect_eq "an unknown record exits 1" 1 "$(reg refs ADR-0099 >/dev/null 2>&1; echo $?)"
expect_pass "... naming it" grep -q "^reg: no record matching 'ADR-0099'" <<<"$(reg refs ADR-0099 2>&1)"
expect_eq "a prefix that does not match the number is refused" 1 \
    "$(reg refs TODO-0001 >/dev/null 2>&1; echo $?)"

test_summary
