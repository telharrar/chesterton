#!/usr/bin/env bash
# Description: `reg reanchor` -- a rename's broken anchors are one command, not
# N hand edits (TODO-0326).
#
# A `git mv` turned every record anchored to the old path into a blocking
# dangling-glob error, repaired only by hand: 21 edits for one rename of a
# heavily cited file. This suite pins what the repair may and may not touch.
# It rewrites a BROKEN anchor when the rename gives exactly one answer, carries
# `check` commands along, and reports rather than rewrites everything else --
# prose, live globs that quietly lost a file, and a rename with two answers.
# And `reg lint` names the command when its errors follow a rename.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
REG="$REPO_ROOT/reg.py"
[[ -f "$REG" ]] || { printf 'missing: %s\n' "$REG"; exit 1; }
command -v git >/dev/null || { printf 'git is required for this suite\n'; exit 1; }

SANDBOX_ROOT="$(mktemp -d)"
cleanup() { rm -rf "${SANDBOX_ROOT:?}"; return 0; }
trap cleanup EXIT

G=(-c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null)
git_() { local d="$1"; shift; git "${G[@]}" -C "$d" "$@"; }
reg() { local d="$1"; shift; python3 -B "$REG_CLI" --root "$d" "$@"; }
mk() {  # mk <dir> <title> <reg new flags...>
    local d="$1" title="$2"; shift 2
    reg "$d" new --kind decision --title "$title" --disposition accepted \
        --reason "because" --reopen-when "never" "$@" >/dev/null 2>&1 \
        || { printf 'mk failed: %s\n' "$title"; return 1; }
}
rec() { find "$1/docs" -name "$2-*.md" | head -1; }   # rec <dir> <id> -> path

new_repo() {  # new_repo <name> -> prints the dir; git-initialised, reg-initialised, committed
    local d="$SANDBOX_ROOT/$1"
    mkdir -p "$d/src/old" "$d/tests"
    git init -q -b main "$d"
    printf 'def load():\n    return 1\n' > "$d/src/engine.py"
    printf 'x = 1\n' > "$d/src/old/a.py"
    printf 'y = 2\n' > "$d/src/old/b.py"
    printf '#!/usr/bin/env bash\nexit 1\n' > "$d/tests/t.sh"
    reg "$d" init >/dev/null 2>&1
    printf '%s' "$d"
}
commit() { git_ "$1" add -A && git_ "$1" commit -qm "${2:-c}"; }

printf '\n=== a git mv of an anchored file ===\n'
R="$(new_repo file)"
mk "$R" "Engine literal" --affects src/engine.py --affects tests/t.sh \
    --symbol 'src/engine.py::load' --check '! bash tests/t.sh'
mk "$R" "Engine again" --affects src/engine.py
mk "$R" "Prose names it" --affects tests/t.sh
printf '\nThe loader lives in src/engine.py, and tests/t.sh.bak is unrelated.\n' >> "$(rec "$R" ADR-0003)"
mk "$R" "Unrelated" --affects src/old/a.py
commit "$R" seed
BEFORE="$(cat "$(rec "$R" ADR-0001)")"
git_ "$R" mv src/engine.py src/core.py
git_ "$R" mv tests/t.sh tests/test_t.sh

OUT="$(reg "$R" lint 2>&1)"; RC=$?
expect_eq "lint blocks on the broken anchors" "1" "$RC"
expect_pass "...and names the repair, with a count" \
    grep -qx 'run: reg reanchor   (6 rewrite(s) follow a rename git sees)' <<<"$OUT"

OUT="$(reg "$R" reanchor --dry-run 2>&1)"; RC=$?
expect_eq "--dry-run exits 0" "0" "$RC"
expect_pass "...prints the plan" grep -q 'ADR-0001  affects: src/engine.py -> src/core.py' <<<"$OUT"
expect_eq "...and writes nothing" "$BEFORE" "$(cat "$(rec "$R" ADR-0001)")"

OUT="$(reg "$R" reanchor 2>&1)"; RC=$?
expect_eq "reanchor exits 0" "0" "$RC"
F1="$(rec "$R" ADR-0001)"
expect_pass "affects follows the file" grep -qx '  - src/core.py' "$F1"
expect_pass "...and the second rename in the same run" grep -qx '  - tests/test_t.sh' "$F1"
expect_pass "symbols follow, the symbol name kept" grep -qx '  - src/core.py::load' "$F1"
expect_pass "check follows" grep -q '^check: .*bash tests/test_t.sh' "$F1"
expect_pass "a second record anchored to it follows too" grep -qx '  - src/core.py' "$(rec "$R" ADR-0002)"
expect_pass "the untouched record is untouched" grep -qx '  - src/old/a.py' "$(rec "$R" ADR-0004)"
CHANGED="$(diff <(printf '%s\n' "$BEFORE") "$F1" | grep -c '^>')"
expect_eq "only the four anchor lines changed in ADR-0001" "4" "$CHANGED"
F3="$(rec "$R" ADR-0003)"
expect_pass "prose naming the old path is reported" \
    grep -q "names a renamed path, not rewritten: ${F3#"$R/"}:.*src/engine.py" <<<"$OUT"
expect_pass "...and not rewritten" grep -q 'lives in src/engine.py' "$F3"
expect_pass "a longer path containing the old one is left alone" grep -q 'tests/t.sh.bak' "$F3"
expect_pass "lint is clean afterwards" reg "$R" lint
OUT="$(reg "$R" reanchor 2>&1)"
expect_pass "a second run finds nothing to rewrite" grep -qx 'nothing to rewrite' <<<"$OUT"

printf '\n=== a directory rename ===\n'
R="$(new_repo dir)"
mk "$R" "Whole dir" --affects 'src/old/**'
mk "$R" "One file" --affects src/old/b.py
commit "$R" seed
git_ "$R" mv src/old src/new
OUT="$(reg "$R" reanchor 2>&1)"; RC=$?
expect_eq "exits 0" "0" "$RC"
expect_pass "a glob follows through its literal head" grep -qx '  - src/new/\*\*' "$(rec "$R" ADR-0001)"
expect_pass "a file inside the directory follows" grep -qx '  - src/new/b.py' "$(rec "$R" ADR-0002)"
expect_pass "lint is clean afterwards" reg "$R" lint

printf '\n=== a live glob is never rewritten, only reported when it lost the file ===\n'
R="$(new_repo live)"
mkdir -p "$R/lib"
mk "$R" "All src python" --affects 'src/*.py'
printf 'z = 3\n' > "$R/src/keep.py"
commit "$R" seed
git_ "$R" mv src/engine.py lib/engine.py
OUT="$(reg "$R" reanchor 2>&1)"; RC=$?
expect_eq "exits 0" "0" "$RC"
expect_pass "the loss is reported" \
    grep -q 'no longer covers: ADR-0001  src/\*.py matched src/engine.py, not lib/engine.py' <<<"$OUT"
expect_pass "...and the glob is untouched" grep -qx '  - src/\*.py' "$(rec "$R" ADR-0001)"

printf '\n=== two answers: reported, nothing written, non-zero ===\n'
R="$(new_repo split)"
mk "$R" "Whole old dir" --affects 'src/old/*.py'
commit "$R" seed
mkdir -p "$R/one" "$R/two"
git_ "$R" mv src/old/a.py one/a.py
git_ "$R" mv src/old/b.py two/b.py
BEFORE="$(cat "$(rec "$R" ADR-0001)")"
OUT="$(reg "$R" reanchor 2>&1)"; RC=$?
expect_eq "exits 1" "1" "$RC"
expect_pass "names both answers" \
    grep -q "unresolved: ADR-0001  affects: src/old/\*.py -- the rename allows 'one/\*.py', 'two/\*.py'" <<<"$OUT"
expect_eq "the record is unchanged" "$BEFORE" "$(cat "$(rec "$R" ADR-0001)")"

printf '\n=== a rename git cannot see: plain mv, untracked ===\n'
R="$(new_repo plain)"
mk "$R" "Quoted anchor" --affects src/engine.py
F="$(rec "$R" ADR-0001)"
sed -i 's|^  - src/engine.py$|  - "src/engine.py"|' "$F"
commit "$R" seed
mv "$R/src/engine.py" "$R/src/core.py"
OUT="$(reg "$R" reanchor 2>&1)"; RC=$?
expect_eq "git mode exits 0 on zero renames" "0" "$RC"
expect_pass "...and says why git saw none" grep -q 'git add it, or run reg reanchor OLD NEW' <<<"$OUT"
OUT="$(reg "$R" reanchor src/engine.py src/core.py 2>&1)"; RC=$?
expect_eq "OLD NEW exits 0" "0" "$RC"
expect_pass "...rewrites it, keeping the author's quotes" grep -qx '  - "src/core.py"' "$F"
expect_pass "lint is clean afterwards" reg "$R" lint

printf '\n=== usage ===\n'
R="$(new_repo usage)"
reg "$R" reanchor src/engine.py >/dev/null 2>&1; RC=$?
expect_eq "OLD without NEW is a usage error" "2" "$RC"
reg "$R" reanchor a b --ref HEAD >/dev/null 2>&1; RC=$?
expect_eq "--ref with OLD NEW is a usage error" "2" "$RC"
OUT="$(reg "$R" reanchor src/engine.py src/nowhere.py 2>&1)"; RC=$?
expect_eq "a NEW that does not exist is a usage error" "2" "$RC"
expect_pass "...naming it" grep -q 'src/nowhere.py does not exist' <<<"$OUT"
reg "$R" reanchor 'src/*.py' src/core.py >/dev/null 2>&1; RC=$?
expect_eq "a glob for OLD is a usage error" "2" "$RC"
NOGIT="$SANDBOX_ROOT/nogit"; mkdir -p "$NOGIT"; printf 'x\n' > "$NOGIT/f.sh"
reg "$NOGIT" init >/dev/null 2>&1
OUT="$(reg "$NOGIT" reanchor 2>&1)"; RC=$?
expect_eq "outside git, the git mode is a usage error" "2" "$RC"
expect_pass "...pointing at OLD NEW" grep -q 'name the rename instead: reg reanchor OLD NEW' <<<"$OUT"

printf '\n=== a registry rooted in a subdirectory of the git repo ===\n'
TOP="$SANDBOX_ROOT/nested"; mkdir -p "$TOP/sub/src"
git init -q -b main "$TOP"
printf 'x\n' > "$TOP/sub/src/m.py"
reg "$TOP/sub" init >/dev/null 2>&1
mk "$TOP/sub" "Nested" --affects src/m.py
commit "$TOP" seed
git_ "$TOP" mv sub/src/m.py sub/src/n.py
OUT="$(reg "$TOP/sub" reanchor 2>&1)"; RC=$?
expect_eq "exits 0" "0" "$RC"
expect_pass "anchors stay relative to the registry, not the git top" \
    grep -qx '  - src/n.py' "$(rec "$TOP/sub" ADR-0001)"

printf '\n=== a clean tree: lint prints no hint ===\n'
R="$(new_repo clean)"
mk "$R" "Fine" --affects src/engine.py
commit "$R" seed
OUT="$(reg "$R" lint 2>&1)"
expect_pass "no reanchor line" bash -c '! grep -q "reg reanchor" <<<"$1"' _ "$OUT"

test_summary
