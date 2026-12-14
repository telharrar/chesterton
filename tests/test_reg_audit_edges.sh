#!/usr/bin/env bash
# Description: edges of the record commands an audit (2026-11-10) found broken.
#
#   * query --file read an existing `app/[id]/page.tsx` as a glob and answered
#     "no records", while the hook delivered them.
#   * new --supersedes X --superseded-by X wrote a supersession cycle.
#   * setup and pre-commit resolved a relative reg.py after changing into --root.
#   * new and set --add-affects wrote anchors lint blocks without a word, and
#     --add-symbol 'x ' added a duplicate.
#   * ordinary Markdown in a record directory blocked reg new and lint.
#   * a negated glob class matched across `/`, and `[[]` warned on stderr.
#   * init accepted record directories outside the repository.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"

SANDBOX="$(mktemp -d)"
cleanup() { rm -rf "${SANDBOX:?}"; return 0; }
trap cleanup EXIT
export PYTHONDONTWRITEBYTECODE=1

reg() { python3 -B "$REG_CLI" --root "$D" "$@"; }
fresh() {
    D="$(mktemp -d "$SANDBOX/repo.XXXXXX")"
    mkdir -p "$D/src" "$D/app/[id]" "$D/node_modules"
    printf 'def f():\n    return 1\n' > "$D/src/a.py"
    printf 'x\n' > "$D/app/[id]/page.tsx"
    printf 'x\n' > "$D/node_modules/x.js"
    git -C "$D" init -q
    reg init >/dev/null 2>&1
}
mk() {  # mk <title> [extra flags]
    local title="$1"; shift
    reg new --kind decision --title "$title" --disposition accepted --reason r \
        --reopen-when w "$@" >/dev/null 2>&1
}
refused() {  # exit 1 with reg's own message, not any failure
    local out rc
    out="$(reg "$@" 2>&1)"; rc=$?
    [[ $rc -eq 1 ]] && grep -q '^reg' <<<"$out"
}

printf 'query --file on a path that spells a glob\n'
fresh
mk 'App routes' --affects 'app/**'
out="$(reg query --file 'app/[id]/page.tsx' 2>&1)"
expect_pass "an existing app/[id]/page.tsx is that file" grep -q 'ADR-0001' <<<"$out"
expect_fail "...not a glob matching nothing" grep -q 'matches no file' <<<"$out"

printf 'supersession cycles in reg new\n'
fresh
mk 'One' --affects src/a.py; mk 'Two' --affects src/a.py
expect_pass "--supersedes X with --superseded-by X is refused" \
    refused new --kind decision --title Three --disposition accepted --affects src/a.py \
        --reason r --reopen-when w --supersedes ADR-0001 --superseded-by ADR-0001
expect_eq "...and writes nothing" "2" "$(ls "$D"/docs/adr/ADR-*.md | wc -l)"
expect_pass "--supersedes X twice is one supersession" \
    reg new --kind decision --title Four --disposition accepted --affects src/a.py \
        --reason r --reopen-when w --supersedes ADR-0002 --supersedes ADR-0002
expect_pass "...and lint is clean" reg lint

printf 'anchors lint blocks, said when they are written\n'
fresh
out="$(reg new --kind decision --title X --disposition accepted --reason r --reopen-when w \
    --affects node_modules/x.js 2>&1)"
expect_pass "new --affects into an excluded directory says lint will block it" \
    grep -q "enters excluded directory 'node_modules'" <<<"$out"
expect_eq "...once, not also as matching nothing" "1" "$(grep -c 'node_modules/x.js' <<<"$out")"
out="$(reg new --kind decision --title Y --disposition accepted --reason r --reopen-when w \
    --affects src/a.py --symbol 'src/a.py::nope' 2>&1)"
expect_pass "new --symbol that does not resolve says so" grep -q "src/a.py::nope" <<<"$out"
mk 'Has f' --affects src/a.py --symbol 'src/a.py::f'
out="$(reg set ADR-0003 --add-affects node_modules/x.js 2>&1)"
expect_pass "set --add-affects into an excluded directory says so too" \
    grep -q "enters excluded directory" <<<"$out"
out="$(reg set ADR-0003 --add-affects 'src/typo*.py' 2>&1)"
expect_pass "set --add-affects that matches nothing yet warns, as new does" \
    grep -q 'matches no file yet' <<<"$out"
reg set ADR-0003 --add-symbol 'src/a.py::f ' >/dev/null 2>&1
expect_eq "set --add-symbol with a trailing space is no second symbol" "1" \
    "$(grep -c 'src/a.py::f' "$(ls "$D"/docs/adr/ADR-0003-*.md)")"

printf 'Markdown that is not a record, in a record directory\n'
fresh
printf '# Contributing\n\nBe kind.\n' > "$D/docs/adr/CONTRIBUTING.md"
expect_pass "reg new is not blocked by it" mk 'After contributing' --affects src/a.py
expect_pass "...nor is lint" reg lint
printf -- '---\nid: ADR-0009\nkind: decision\n---\n' > "$D/docs/adr/misnamed.md"
expect_fail "a record misnamed by hand still loads, so lint names it" reg lint

printf 'glob classes\n'
fresh
mk 'Not underscore files' --affects 'src/a[!_].py'
mkdir -p "$D/src/a" && printf 'x\n' > "$D/src/a/.py"
expect_fail "a negated class does not match across /" grep -q 'ADR-0001' <<<"$(reg query --file 'src/a/.py' 2>/dev/null)"
mk 'The id route' --affects 'app/[[]id]/page.tsx'
err="$(reg query --file 'app/[id]/page.tsx' 2>&1 >/dev/null)"
expect_fail "[[] spells a literal [ with no warning on stderr" grep -q 'Warning' <<<"$err"

printf 'record directories stay inside the repository\n'
fresh
E="$(mktemp -d "$SANDBOX/init.XXXXXX")"
out="$(python3 -B "$REG_CLI" --root "$E" init --record-dir ../escape 2>&1)"; rc=$?
expect_eq "init --record-dir ../escape is refused (exit 1)" "1" "$rc"
expect_fail "...and creates nothing outside" test -e "$SANDBOX/escape"
out="$(python3 -B "$REG_CLI" --root "$E" init --adr-dir /tmp/abs-adr 2>&1)"; rc=$?
expect_eq "init --adr-dir /abs is refused (exit 1)" "1" "$rc"

# The same escape spelled by the tree, not the config: a committed symlink
# (TODO-0584). The text `docs/registry` passes the lexical check.
fresh
OUTSIDE="$(mktemp -d "$SANDBOX/outside.XXXXXX")"
mv "$D/docs/registry" "$D/docs/registry.real"
ln -s "$OUTSIDE" "$D/docs/registry"
out="$(reg new --kind deferred --title 'Escapes' --affects 'src/a.py' --disposition open \
    --reason r --reopen-when w 2>&1)"; rc=$?
expect_eq "new into a record directory symlinked outside is refused (exit 1)" "1" "$rc"
expect_pass "...naming the directory as outside the repository" \
    grep -qF "record_dirs: 'docs/registry' leads outside the repository" <<<"$out"
expect_eq "...and writes nothing there" "" "$(ls -A "$OUTSIDE")"
out="$(reg lint 2>&1)"; rc=$?
expect_eq "lint refuses it too, rather than reading records from outside" "1" "$rc"
rm "$D/docs/registry"
ln -s "$D/docs/registry.real" "$D/docs/registry"
mk 'Inside link' --affects 'src/a.py'
expect_pass "a symlink that stays inside the repository still works" \
    test -n "$(ls "$D/docs/registry.real")"
ln -s "$OUTSIDE" "$D/docs/adr-out"
mkdir "$OUTSIDE/sub"
awk '{ sub(/^adr_dir: docs\/adr$/, "adr_dir: docs/adr-out/sub") } 1' "$D/.reg/config" > "$D/cfg" \
    && mv "$D/cfg" "$D/.reg/config"
out="$(reg query --open 2>&1)"; rc=$?
expect_eq "an adr_dir under a symlinked parent is refused" "1" "$rc"
expect_pass "...as adr_dir" grep -qF "adr_dir: 'docs/adr-out/sub' leads outside" <<<"$out"

printf 'the invoked reg, resolved before --root\n'
fresh
CFG="$SANDBOX/claudecfg"
out="$(cd "$REPO_ROOT" && python3 -B reg.py --root "$D" setup claude --config-dir "$CFG" --dry-run 2>&1)"
expect_pass "setup names this reg.py, not one under --root" \
    grep -qF "REG_BIN='$REPO_ROOT/reg.py'" <<<"$out"
out="$(cd "$REPO_ROOT" && python3 -B reg.py --root "$D" pre-commit lint 2>&1)"; rc=$?
expect_eq "pre-commit runs from --root with a relative reg.py" "0" "$rc"

test_summary
