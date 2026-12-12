#!/usr/bin/env bash
# Description: `reg retire` and `.reg/tombstones` -- a record can leave the
# registry, and its number is never handed out again.
#
# Before retire, a record could only ever be hidden: SCHEMA said "never deleted",
# and deleting the newest file by hand let `next_number` re-issue its number
# while commits, comments and other records still cited it. A tombstone is the
# one line that keeps the number taken and the citations resolvable after the
# file is gone; git keeps the text.
#
# Runnable directly; stdlib python3 only, like reg itself.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"

SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT

reg() { python3 -B "$REG_CLI" --root "$D" "$@"; }

# A fresh git repository with a registry holding FLBK-0001 and FLBK-0002.
fresh() {
    D="$(mktemp -d "$SANDBOX/repo.XXXXXX")"
    git -C "$D" init -q
    mkdir -p "$D/src"; : > "$D/src/a.py"; : > "$D/src/b.py"
    reg init >/dev/null 2>&1
    reg new --kind fallback --title 'First' --affects 'src/a.py' \
        --disposition unreviewed >/dev/null 2>&1
    reg new --kind fallback --title 'Second' --affects 'src/b.py' \
        --disposition unreviewed >/dev/null 2>&1
}
# tomb <id> <disposition> <path> [replaced-by] -- one hand-written tombstone line.
tomb() {
    [[ -f "$D/.reg/tombstones" ]] || printf '# reg tombstones\n' > "$D/.reg/tombstones"
    printf '%s\t2026-11-22\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "${4:--}" "A removed record" \
        >> "$D/.reg/tombstones"
}
new_id() { reg new --kind fallback --title "$1" --affects 'src/a.py' \
               --disposition unreviewed 2>/dev/null | awk '{print $1}'; }

printf 'tombstones and allocation\n'
fresh
tomb FLBK-0003 eliminated docs/registry/FLBK-0003-gone.md
expect_eq "a tombstoned number is never reissued" "FLBK-0004" "$(new_id 'Third')"

fresh
tomb FLBK-0002 eliminated docs/registry/FLBK-0002-second.md
rm "$D"/docs/registry/FLBK-0002-*.md
expect_eq "retiring the newest record does not free its number" "FLBK-0003" "$(new_id 'Third')"

fresh
printf '# reg tombstones\nFLBK-0009\tgarbage\n' > "$D/.reg/tombstones"
out="$(reg new --kind fallback --title 'Third' --affects 'src/a.py' --disposition unreviewed 2>&1)"; rc=$?
expect_eq "an unreadable tombstone line refuses allocation" "1" "$rc"
expect_pass "... naming the file and the line" grep -q '\.reg/tombstones.*line 2' <<<"$out"
expect_fail "... and writes nothing" compgen -G "$D/docs/registry/FLBK-0003-*.md"

printf 'lint\n'
lint_out() { reg lint 2>&1; }
fresh
tomb FLBK-0003 eliminated docs/registry/FLBK-0003-gone.md
reg set 0001 --append-body 'The parser used to fall back as FLBK-0003 recorded.' >/dev/null 2>&1
expect_pass "a prose citation of a removed record lints clean" reg lint

printf '# @reg FLBK-0003\n' > "$D/src/a.py"
out="$(lint_out)"
expect_pass "an @reg marker naming a removed record is dangling-marker" \
    grep -q 'dangling-marker' <<<"$out"
expect_pass "... saying it names a removed record" grep -q 'names a removed record' <<<"$out"

fresh
tomb FLBK-0002 eliminated docs/registry/FLBK-0002-second.md
expect_pass "a live record holding a tombstoned id is tombstone-collision" \
    grep -q 'tombstone-collision' <<<"$(lint_out)"

fresh
printf '# reg tombstones\nnot a tombstone\n' > "$D/.reg/tombstones"
expect_pass "an unreadable tombstone line is tombstone-unreadable" \
    grep -q 'tombstone-unreadable' <<<"$(lint_out)"

fresh
reg new --kind decision --title 'Old way' --affects 'src/a.py' --disposition accepted >/dev/null 2>&1
reg new --kind decision --title 'New way' --affects 'src/a.py' --disposition accepted \
    --supersedes ADR-0003 >/dev/null 2>&1
expect_pass "a supersedes entry naming a removed record lints clean" \
    bash -c 'f=$(ls "$1"/docs/adr/ADR-0003-*.md); rm "$f"; printf "%s\t2026-11-22\tsuperseded\t%s\tADR-0004\tOld way\n" ADR-0003 "${f#$1/}" >> "$1/.reg/tombstones"; python3 -B "$2" --root "$1" lint' _ "$D" "$REG_CLI"

fresh
reg new --kind decision --title 'Old way' --affects 'src/a.py' --disposition accepted >/dev/null 2>&1
reg new --kind decision --title 'New way' --affects 'src/a.py' --disposition accepted \
    --supersedes ADR-0003 >/dev/null 2>&1
f=$(ls "$D"/docs/adr/ADR-0004-*.md); rm "$f"; tomb ADR-0004 accepted "${f#"$D"/}"
expect_pass "superseded_by naming a removed record is supersede-removed" \
    grep -q 'supersede-removed' <<<"$(lint_out)"

expect_pass "the lint self-test plants every rule" reg lint --self-test

printf 'retire\n'
# refused <args...> -- exit 1 with reg's own message, not any failure.
refused() {
    local out rc
    out="$(reg "$@" 2>&1)"; rc=$?
    [[ $rc -eq 1 ]] && grep -q '^reg' <<<"$out"
}
fresh
reg new --kind deferred --title 'Cache is never pruned' --affects 'src/a.py' \
    --disposition 'done' --reopen-when 'The cache grows again' >/dev/null 2>&1
reg set 0002 --append-body 'Kept until TODO-0003 closed.' >/dev/null 2>&1
TODO_PATH="$(cd "$D" && ls docs/registry/TODO-0003-*.md)"
out="$(reg retire TODO-0003 2>&1)"; rc=$?
expect_eq "reg retire exits 0" "0" "$rc"
expect_fail "... deletes the record file" test -e "$D/$TODO_PATH"
expect_pass "... and writes its tombstone" \
    grep -qP "^TODO-0003\t$(date +%F)\tdone\t${TODO_PATH//./\\.}\t-\tCache is never pruned$" "$D/.reg/tombstones"
expect_pass "... and says a prose citation now resolves to it" grep -q '1 record(s) cite it' <<<"$out"
expect_pass "the registry still lints clean" reg lint
show="$(reg show TODO-0003 2>&1)"; rc=$?
expect_eq "reg show on a retired id exits 0" "0" "$rc"
expect_pass "... and says it was removed and how to recover it" \
    bash -c 'grep -q removed <<<"$1" && grep -q -- "--diff-filter=D" <<<"$1"' _ "$show"
expect_pass "reg refs on a retired id lists who cites it" \
    grep -q 'FLBK-0002' <<<"$(reg refs TODO-0003 2>&1)"
expect_eq "the next record does not reuse the number" "FLBK-0004" "$(new_id 'Fourth')"

fresh
out="$(reg retire FLBK-0001 2>&1)"; rc=$?
expect_eq "retiring a record still in force is allowed" "0" "$rc"
expect_pass "... with a warning that it was" grep -q 'still in force' <<<"$out"

fresh
printf '# @reg FLBK-0001\n' > "$D/src/a.py"
expect_pass "a record an @reg marker names is refused" refused retire FLBK-0001
expect_pass "... naming the marker" grep -q 'src/a.py:1' <<<"$(reg retire FLBK-0001 2>&1)"
expect_pass "... and nothing is written" bash -c 'ls "$1"/docs/registry/FLBK-0001-*.md && ! test -e "$1/.reg/tombstones"' _ "$D"

fresh
reg new --kind decision --title 'Old way' --affects 'src/a.py' --disposition accepted >/dev/null 2>&1
reg new --kind decision --title 'New way' --affects 'src/a.py' --disposition accepted \
    --supersedes ADR-0003 >/dev/null 2>&1
expect_pass "a successor another record's superseded_by names is refused" refused retire ADR-0004
expect_pass "the record it replaced can be retired" reg retire ADR-0003

fresh
expect_pass "--replaced-by naming nothing is refused" refused retire FLBK-0001 --replaced-by ADR-0999
reg new --kind decision --title 'Instead' --affects 'src/a.py' --disposition accepted >/dev/null 2>&1
expect_pass "--replaced-by a live record is written to the tombstone" \
    bash -c 'python3 -B "$2" --root "$1" retire FLBK-0001 --replaced-by ADR-0003 >/dev/null 2>&1 && grep -qP "^FLBK-0001\t.*\tADR-0003\t" "$1/.reg/tombstones"' _ "$D" "$REG_CLI"
expect_pass "retiring an already retired id is refused" refused retire FLBK-0001
expect_pass "... saying it is already removed" grep -q 'already removed' <<<"$(reg retire FLBK-0001 2>&1)"

fresh
out="$(reg retire FLBK-0001 --dry-run 2>&1)"; rc=$?
expect_eq "--dry-run exits 0" "0" "$rc"
expect_pass "... and writes nothing" bash -c 'ls "$1"/docs/registry/FLBK-0001-*.md && ! test -e "$1/.reg/tombstones"' _ "$D"

printf 'every allocator honours tombstones\n'
gitc() { git -C "$D" -c user.name=t -c user.email=t@example.invalid "$@"; }
fresh
gitc add -A; gitc commit -qm base
gitc branch side
reg new --kind deferred --title 'Third' --affects 'src/a.py' --disposition 'done' \
    --reopen-when 'never' >/dev/null 2>&1
gitc add -A; gitc commit -qm third
reg retire TODO-0003 >/dev/null 2>&1; gitc add -A; gitc commit -qm retire
gitc checkout -q side
expect_eq "a branch forked before a retire does not reissue the number" "FLBK-0004" "$(new_id 'On side')"
gitc add -A; gitc commit -qm side-new
reg retire FLBK-0004 >/dev/null 2>&1; gitc add -A; gitc commit -qm side-retire
gitc checkout -q -
expect_eq "nor does main reissue a number retired on a branch" "FLBK-0005" "$(new_id 'On main')"

fresh
reg new --kind fallback --title 'Third' --affects 'src/a.py' --disposition unreviewed >/dev/null 2>&1
reg retire FLBK-0002 >/dev/null 2>&1
THIRD="$(cd "$D" && ls docs/registry/FLBK-0003-*.md)"
out="$(reg renumber "$THIRD" 2 2>&1)"; rc=$?
# Exit 2, as every renumber refusal is, "already taken" included.
expect_eq "renumber refuses to move a record onto a tombstoned number" "2" "$rc"
expect_pass "... and names it as retired" grep -q 'retired' <<<"$out"

fresh
reg retire FLBK-0002 >/dev/null 2>&1
mkdir -p "$D/old"
printf '# 2. Use X\n\nDate: 2020-01-01\n\n## Status\n\nAccepted\n\n## Context\n\nc\n\n## Decision\n\nd\n\n## Consequences\n\ne\n' \
    > "$D/old/0002-use-x.md"
reg import old >/dev/null 2>&1
expect_fail "import does not keep a source number that is tombstoned" \
    compgen -G "$D/docs/adr/ADR-0002-*.md"
expect_pass "... and the registry lints clean" bash -c '! python3 -B "$2" --root "$1" lint 2>&1 | grep -q tombstone-collision' _ "$D" "$REG_CLI"

fresh
reg set 0001 --append-body "$(printf 'word %.0s' $(seq 1 300))" >/dev/null 2>&1
reg lint --write-baseline --accept-new >/dev/null 2>&1
reg retire FLBK-0001 >/dev/null 2>&1
expect_fail "retire drops the record's own budget-baseline entries" \
    grep -q '^FLBK-0001 ' "$D/.reg/budget-baseline"
expect_pass "... so lint has no stale-baseline after a clean retire" \
    bash -c '! python3 -B "$2" --root "$1" lint 2>&1 | grep -q stale-baseline' _ "$D" "$REG_CLI"

printf 'the render hint\n'
fresh
printf 'render_targets:\n  - agents\n' >> "$D/.reg/config"
reg new --kind deferred --title 'Closed' --affects 'src/a.py' --disposition 'done' \
    --reopen-when 'never' >/dev/null 2>&1
expect_fail "a settled record had no rendered rule, so no render hint" \
    grep -q 'reg render' <<<"$(reg retire TODO-0003 2>&1)"
expect_pass "a live one did, so the hint is printed" \
    grep -q 'reg render' <<<"$(reg retire FLBK-0001 2>&1)"

printf 'interrupted and repeated retires\n'
fresh
P1="$(cd "$D" && ls docs/registry/FLBK-0001-*.md)"
tomb FLBK-0001 unreviewed "$P1"      # the tombstone landed, the delete did not
expect_pass "an interrupted retire is reported as one, with the command that finishes it" \
    grep -q 'interrupted.*reg retire FLBK-0001' <<<"$(lint_out)"
expect_pass "re-running retire finishes it" reg retire FLBK-0001
expect_fail "... deleting the file" test -e "$D/$P1"
expect_eq "... without a second tombstone line" "1" "$(grep -c '^FLBK-0001' "$D/.reg/tombstones")"
tomb FLBK-0001 unreviewed "$P1"
expect_pass "a duplicated tombstone line is tombstone-duplicate" \
    grep -q 'tombstone-duplicate' <<<"$(lint_out)"

printf 'retire refusals and cleanup\n'
fresh
printf -- '---\nid: [nope\n---\n' > "$D/docs/registry/FLBK-0009-bad.md"
expect_pass "retire refuses while a record cannot be read" refused retire FLBK-0001
expect_pass "... saying so" grep -q 'cannot be read' <<<"$(reg retire FLBK-0001 2>&1)"

fresh
reg new --kind deferred --title 'Closed' --affects 'src/a.py' --disposition 'done' \
    --reopen-when 'never' >/dev/null 2>&1
expect_pass "--replaced-by a closed record is refused" refused retire FLBK-0001 --replaced-by TODO-0003
expect_pass "... naming its disposition" \
    grep -q 'done' <<<"$(reg retire FLBK-0001 --replaced-by TODO-0003 2>&1)"

fresh
printf 'FLBK-0001 unanchored-body-path it names a fixture path, not a repo path\n' >> "$D/.reg/lint-acks"
reg retire FLBK-0001 >/dev/null 2>&1
expect_fail "retire drops the record's own .reg/lint-acks lines" grep -q '^FLBK-0001 ' "$D/.reg/lint-acks"

fresh
printf '# reg tombstones\n\xff\n' > "$D/.reg/tombstones"
out="$(reg new --kind fallback --title 'Third' --affects 'src/a.py' --disposition unreviewed 2>&1)"
expect_pass "a whole-file tombstones error does not say 'line 0'" bash -c '! grep -q "line 0" <<<"$1"' _ "$out"

printf 'renumber --collisions carries a body entry\n'
for side in first twin; do
    fresh
    gitc add -A; gitc commit -qm base
    cp "$D"/docs/registry/FLBK-0001-*.md "$D/docs/registry/FLBK-0001-twin.md"
    sed -i 's/^title: First$/title: Twin/' "$D/docs/registry/FLBK-0001-twin.md"
    if [[ $side == first ]]; then LONG="$(ls "$D"/docs/registry/FLBK-0001-first.md)"
    else LONG="$D/docs/registry/FLBK-0001-twin.md"; fi
    printf '
%s
' "$(printf 'word %.0s' $(seq 1 300))" >> "$LONG"
    printf 'FLBK-0001 body\n' > "$D/.reg/budget-baseline"
    reg renumber --collisions >/dev/null 2>&1
    expect_pass "after the repair, a long body on the $side twin stays grandfathered under its id" \
        bash -c '! python3 -B "$2" --root "$1" lint 2>&1 | grep -qE "body-too-long-new|stale-baseline"' _ "$D" "$REG_CLI"
done

fresh
cp "$D"/docs/registry/FLBK-0001-*.md "$D/docs/registry/FLBK-0001-twin.md"
sed -i 's/^title: First$/title: Twin/' "$D/docs/registry/FLBK-0001-twin.md"
expect_pass "an id two files share is refused" refused retire FLBK-0001
expect_pass "... pointing at renumber --collisions" \
    grep -q 'renumber --collisions' <<<"$(reg retire FLBK-0001 2>&1)"

test_summary
