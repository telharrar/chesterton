#!/usr/bin/env bash
# Description: Small `reg init` / `reg new` edges (TODO-0442), and what an
# adopter outside this repository is pointed at (TODO-0438).
#
# Pinned here, one block each:
#   - `init` picks the langset from the tree instead of assuming python, says
#     which and why, and still takes --langset over it;
#   - `new` scaffolds a body prompt that fits the kind;
#   - `new` warns when an --affects glob matches nothing, and still writes;
#   - `new -h` lists every kind's dispositions, rendered from the kind table;
#   - `init` names no path only this repository has, and the README's release
#     pins name the release this reg is.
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

reg() { local d="$1"; shift; python3 -B "$REG_CLI" --root "$d" "$@"; }
langset_of() { sed -n 's/^langset: *//p' "$1/.reg/config"; }

printf 'init: the langset comes from the tree\n'
D="$(mktemp -d "$SANDBOX/sh.XXXXXX")"
mkdir -p "$D/bin" "$D/lib"
for i in 1 2 3; do : > "$D/bin/t$i.sh"; done
: > "$D/lib/one.py"
out="$(reg "$D" init)"
expect_eq "a shell-heavy tree gets langset: shell" "shell" "$(langset_of "$D")"
expect_pass "... and init says which, and on what evidence" \
    grep -q '^  langset: shell (files by extension: 3 shell, 1 python;' <<<"$out"
D="$(mktemp -d "$SANDBOX/empty.XXXXXX")"
out="$(reg "$D" init)"
expect_eq "a tree with no source files falls back to python" "python" "$(langset_of "$D")"
expect_pass "... and says it found none" grep -q 'langset: python (no source files found' <<<"$out"
D="$(mktemp -d "$SANDBOX/flag.XXXXXX")"
: > "$D/a.sh"
out="$(reg "$D" init --langset rust)"
expect_eq "--langset still wins" "rust" "$(langset_of "$D")"
expect_fail "... and no detection is reported" grep -q 'langset:' <<<"$out"
D="$(mktemp -d "$SANDBOX/skip.XXXXXX")"
mkdir -p "$D/node_modules/x" "$D/src"
for i in 1 2 3; do : > "$D/node_modules/x/m$i.js"; done
: > "$D/src/main.go"
reg "$D" init >/dev/null
expect_eq "an excluded tree does not vote" "go" "$(langset_of "$D")"

printf 'new: a body prompt per kind\n'
D="$(mktemp -d "$SANDBOX/new.XXXXXX")"
mkdir -p "$D/src"; : > "$D/src/a.py"
reg "$D" init >/dev/null
body_of() { reg "$D" show "$1" --json | python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["body"].strip())'; }
reg "$D" new --kind decision --title 'Pick one' --affects src/a.py --disposition proposed >/dev/null 2>&1
reg "$D" new --kind constant --title 'A number' --affects src/a.py --disposition eliminated \
    --value 42 >/dev/null 2>&1
expect_pass "a decision is asked for its alternatives" grep -q 'alternatives' <<<"$(body_of ADR-0001)"
expect_pass "a constant is asked where its value comes from" \
    grep -q 'where the value comes from' <<<"$(body_of CONS-0002)"
expect_fail "... and neither gets the fallback's prompt" grep -q 'blast radius' \
    <<<"$(body_of ADR-0001; body_of CONS-0002)"
expect_eq "every kind has a prompt of its own" "" "$(python3 -B - "$REPO_ROOT" <<'PY'
import sys; sys.path.insert(0, sys.argv[1])
from reglib.record import KINDS
prompts = [k.body_prompt for k in KINDS.values()]
print(", ".join(k.name for k in KINDS.values() if not k.body_prompt or prompts.count(k.body_prompt) > 1))
PY
)"

printf 'new: an --affects glob matching nothing is warned about\n'
err="$(reg "$D" new --kind deferred --title 'Later' --affects 'src/later.py' --disposition open 2>&1 >/dev/null)"
expect_pass "the dangling glob is named, with the gate it will hit" \
    grep -q "affects glob 'src/later.py' matches no file yet; .*dangling-glob" <<<"$err"
expect_pass "... and the record is still written" bash -c 'ls "$1"/docs/registry/TODO-0003-*.md' _ "$D"
err="$(reg "$D" new --kind deferred --title 'Now' --affects 'src/*.py' --disposition open 2>&1 >/dev/null)"
expect_fail "a glob that matches says nothing" grep -q 'matches no file' <<<"$err"
err="$(reg "$D" new --kind deferred --title 'Dir' --affects 'src' --disposition open 2>&1 >/dev/null)"
expect_pass "a bare directory warns too, as lint would refuse it" grep -q "affects glob 'src'" <<<"$err"

printf 'new -h: every kind and its dispositions\n'
help="$(python3 -B "$REG_CLI" new -h)"
expect_eq "one line per kind, read off the kind table" "" "$(python3 -B - "$REPO_ROOT" "$help" <<'PY'
import sys; sys.path.insert(0, sys.argv[1])
from reglib.record import KINDS
help_text = sys.argv[2]
print(", ".join(k.name for k in KINDS.values()
                if f"  {k.name} ({k.prefix}): {', '.join(k.disposition_names)}" not in help_text))
PY
)"

printf 'adoption: nothing points into this repository\n'
D="$(mktemp -d "$SANDBOX/adopt.XXXXXX")"
out="$(reg "$D" init 2>&1)"
expect_fail "init names no data/ path, which an adopter's tree does not have" grep -q 'data/' <<<"$out"
expect_pass "... and still says how to wire the gate" grep -q 'reg init --pre-commit' <<<"$out"
ver="$(python3 -B "$REG_CLI" --version | awk '{print $2}')"
README="$REPO_ROOT/README.md"
expect_pass "the version was read" test -n "$ver"
expect_eq "every release pinned in the README is this one" "v$ver" \
    "$(grep -oE '(rev: |--branch )v[0-9][0-9.]*[0-9]' "$README" | sed 's/.* //' | sort -u | tr '\n' ' ' | sed 's/ $//')"
expect_pass "the README's CI job runs lint" grep -q 'chesterton/reg.py" lint$' "$README"
expect_fail "... and no CI step runs verify" grep -qE '^\s*- run: .*reg\.py"? verify' "$README"

test_summary
