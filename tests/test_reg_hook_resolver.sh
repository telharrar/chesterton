#!/usr/bin/env bash
# Description: The reg pre-commit hooks carry byte-identical CLI resolvers (TODO-0354).
#
# Every script in hooks/ defines its own `_reg_bin` -- $REG_BIN, then
# reg.py beside the hook's directory, then `reg` on PATH. The copies are kept on
# purpose: each hook is then a single file that still works when vendored or
# wired by absolute path, which a shared sourced library would break. What the
# copies cost is that a change to the lookup order made in one hook only is wrong
# in the others, silently. This suite is what makes that loud: every hook's
# resolver must be the same bytes, a fourth hook is included automatically, and
# the check is proven to fire on a planted divergence.
#
# What each hook does when resolution FAILS is deliberately different (lint and
# render block, scan shrugs) and lives outside the function, so it is not pinned.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
HOOKS="$REPO_ROOT/hooks"

SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT

resolver() { sed -n '/^_reg_bin() {/,/^}/p' "$1"; }

# identical <dir> -- every *.sh in <dir> defining _reg_bin defines the same one.
# Prints the first file that differs from the first definition found.
identical() {
    local f ref="" ref_file="" body
    for f in "$1"/*.sh; do
        body="$(resolver "$f")"
        [[ -n "$body" ]] || continue
        if [[ -z "$ref_file" ]]; then ref="$body"; ref_file="$f"; continue; fi
        [[ "$body" == "$ref" ]] || { printf 'differs: %s vs %s\n' "${f##*/}" "${ref_file##*/}"; return 1; }
    done
    [[ -n "$ref_file" ]]
}

printf 'the shipped hooks\n'
n=0
for f in "$HOOKS"/*.sh; do [[ -n "$(resolver "$f")" ]] && n=$((n + 1)); done
expect_eq "all three hooks define a resolver" 3 "$n"
expect_pass "every copy is byte-identical" identical "$HOOKS"
# in_order <body> -- the first line naming each source ascends: env, sibling, PATH.
in_order() {
    local a b c
    a="$(grep -n 'REG_BIN' <<<"$1" | head -1 | cut -d: -f1)"
    b="$(grep -n '/reg\.py' <<<"$1" | head -1 | cut -d: -f1)"
    c="$(grep -n 'command -v reg' <<<"$1" | head -1 | cut -d: -f1)"
    [[ -n "$a" && -n "$b" && -n "$c" ]] && (( a < b && b < c ))
}
expect_pass "... and it looks up \$REG_BIN, the sibling reg.py and PATH, in that order" \
    in_order "$(resolver "$HOOKS/pre-commit-reg-lint.sh")"
expect_fail "... which a PATH-first resolver would fail" \
    in_order "$(printf '%s\n' 'c="$(command -v reg)"' '[[ -n "${REG_BIN:-}" ]]' 'c=x/reg.py')"

printf 'the check fires\n'
mkdir -p "$SANDBOX/hooks"
for f in "$HOOKS"/*.sh; do python3 -c 'import shutil,sys; shutil.copy(*sys.argv[1:])' "$f" "$SANDBOX/hooks/"; done
python3 - "$SANDBOX/hooks/pre-commit-reg-scan.sh" <<'PY'
import sys
p = sys.argv[1]; t = open(p).read()
old = 'command -v reg 2>/dev/null'
assert t.count(old) == 1
open(p, "w").write(t.replace(old, 'command -v reg-dev 2>/dev/null'))
PY
expect_fail "a lookup changed in one hook only is caught" identical "$SANDBOX/hooks"
expect_pass "... naming the file that drifted" \
    grep -q 'pre-commit-reg-scan.sh' <<<"$(identical "$SANDBOX/hooks")"

test_summary
