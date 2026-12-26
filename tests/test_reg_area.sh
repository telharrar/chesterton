#!/usr/bin/env bash
# Description: `area:` -- one area of work per record, from the list a
# repository defines in `.reg/config` (`areas:`).
#
# The list is what keeps the counts meaning something: a name that is not on it
# is refused when written and an error in lint, so "licence" and "licensing"
# never split one heap in two. A repository without the list must see nothing
# new, which is why every rule here is also run without it.
#
# Runnable directly; stdlib python3 only, like reg itself.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"

SANDBOX="$(mktemp -d)"
trap 'rm -rf "${SANDBOX:?}"' EXIT

reg() { python3 -B "$REG_CLI" --root "$D" "$@"; }

# A registry with an open deferral (0001) and an accepted decision (0002), and
# the areas given as arguments.
fresh() {
    D="$(mktemp -d "$SANDBOX/repo.XXXXXX")"
    mkdir -p "$D/src"; : > "$D/src/a.py"
    reg init >/dev/null 2>&1
    if (( $# )); then printf 'areas:\n' >> "$D/.reg/config"; printf '  - %s\n' "$@" >> "$D/.reg/config"; fi
    reg new --kind deferred --title 'Cache is never pruned' --affects src/a.py \
        --disposition open >/dev/null 2>&1
    reg new --kind decision --title 'Use a cache' --affects src/a.py \
        --disposition accepted >/dev/null 2>&1
    TODO="$(ls "$D"/docs/registry/TODO-0001-*.md)"
    ADR="$(ls "$D"/docs/adr/ADR-0002-*.md)"
}
new_todo() { reg new --kind deferred --title "$1" --affects src/a.py --disposition open "${@:2}"; }
# says "<desc>" "<exit>" "<text>" reg-args...  -- the exit code, and the text on either stream
says() {
    local desc="$1" want="$2" text="$3" out rc; shift 3
    out="$(reg "$@" 2>&1)"; rc=$?
    if [[ $rc -eq $want ]] && grep -qF -- "$text" <<<"$out"; then
        printf '  ok %s\n' "$desc"; PASS=$((PASS + 1))
    else
        printf '  FAIL %s (exit %d, want %d; want text: %s)\n%s\n' "$desc" "$rc" "$want" "$text" "$out"
        FAIL=$((FAIL + 1))
    fi
}
ids() { reg query --ids "$@" 2>/dev/null | paste -sd' ' -; }
rules() { reg lint 2>&1 | grep -oE '(unknown|missing)-area' | sort | paste -sd' ' -; }

printf 'writing it\n'
fresh product licensing
expect_pass "reg new takes an area on the list" new_todo 'Pick a licence' --area licensing
expect_eq "... and writes it" "area: licensing" "$(grep '^area:' "$D"/docs/registry/TODO-0003-*.md)"
says "a name off the list is refused, naming the ones on it" 1 "product, licensing" \
    new --kind deferred --title 'X' --affects src/a.py --disposition open --area licence
says "so is an empty one" 1 "area" \
    new --kind deferred --title 'X' --affects src/a.py --disposition open --area ''
expect_eq "... and no record is left behind" "3" "$(reg query --ids | wc -l)"
expect_pass "reg set gives an area" reg set 0001 --area product
expect_eq "... and writes it" "area: product" "$(grep '^area:' "$TODO")"
expect_pass "a closed record may have one too" reg set 0002 --area product
says "reg set refuses a name off the list" 1 "product, licensing" set 0001 --area licence
expect_eq "... and leaves the record alone" "area: product" "$(grep '^area:' "$TODO")"
expect_pass "--unset area removes it" reg set 0001 --unset area
expect_eq "... from the header" "" "$(grep '^area:' "$TODO")"

printf 'without a list\n'
fresh
says "reg new refuses an area and names the key" 1 "areas:" \
    new --kind deferred --title 'X' --affects src/a.py --disposition open --area product
says "so does reg set" 1 "areas:" set 0001 --area product
printf 'area: stray\n' > "$SANDBOX/line"
python3 - "$TODO" <<'PY'
import sys
p = sys.argv[1]
text = open(p, encoding="utf-8").read()
open(p, "w", encoding="utf-8").write(text.replace("affects:", "area: stray\naffects:", 1))
PY
expect_eq "lint says nothing about areas" "" "$(rules)"

printf 'the list itself\n'
for bad in Product 'two words' none ''; do
    fresh; printf 'areas:\n  - product\n  - "%s"\n' "$bad" >> "$D/.reg/config"
    says "an area named '$bad' is refused, key and value" 1 "areas: '$bad'" query
done
fresh; printf 'areas:\n  - product\n  - product\n' >> "$D/.reg/config"
says "so is a repeated one" 1 "areas: 'product'" query
fresh; printf 'areas: product\n' >> "$D/.reg/config"
expect_pass "a list of one may be written as a scalar" reg set 0001 --area product
expect_pass "reg init offers the key as a comment" grep -q '^# areas:' "$D/.reg/config"
expect_eq "... and sets no list" "" "$(fresh >/dev/null; grep '^areas:' "$D/.reg/config")"

printf 'reading it\n'
fresh product licensing infrastructure-security
reg set 0001 --area product >/dev/null 2>&1
new_todo 'Pick a licence' --area licensing >/dev/null 2>&1
new_todo 'Unlabelled' >/dev/null 2>&1
expect_eq "--area filters" "TODO-0001" "$(ids --area product)"
expect_eq "it repeats" "TODO-0001 TODO-0003" "$(ids --area product --area licensing)"
expect_eq "none selects the records without one" "ADR-0002 TODO-0004" "$(ids --area none)"
expect_eq "it combines with the other filters" "TODO-0004" "$(ids --area none --open)"
expect_eq "none combines with a name" "TODO-0001 ADR-0002 TODO-0004" "$(ids --area none --area product)"
says "an area with no record is an empty answer" 0 "no records" query --area infrastructure-security
says "an unknown one is a refusal, never an empty answer" 2 "product, licensing, infrastructure-security" \
    query --area licence
says "the listing says what it was filtered by" 0 "area product" query --area product
says "reg query shows the area" 0 "    area: product" query --area product
says "reg show does too" 0 "area: product" show 0001
expect_eq "the JSON carries it" "product" \
    "$(reg query --area product --json | python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["area"])')"
expect_eq "the hook's form does not" "" "$(reg query --file src/a.py --compact | grep -i 'area')"

printf 'lint\n'
expect_eq "an open record without one is a warning" "missing-area" "$(rules)"
expect_pass "... which does not block" reg lint
reg set 0004 --area licensing >/dev/null 2>&1
expect_eq "a closed record needs none" "" "$(rules)"
python3 - "$D" <<'PY'
import glob, sys
d = sys.argv[1]
def edit(pat, old, new):
    p = glob.glob(f"{d}/{pat}")[0]
    text = open(p, encoding="utf-8").read()
    assert old in text, (p, old)
    open(p, "w", encoding="utf-8").write(text.replace(old, new, 1))
edit("docs/registry/TODO-0004-*.md", "area: licensing\n", "imported: 2026-12-01\n")
PY
expect_eq "nor does an import nobody has triaged" "" "$(rules)"
python3 - "$D/.reg/config" <<'PY'
import sys
p = sys.argv[1]
text = open(p, encoding="utf-8").read()
open(p, "w", encoding="utf-8").write(text.replace("  - licensing\n", ""))
PY
expect_eq "a name taken off the list is an error on each record using it" "unknown-area" "$(rules)"
expect_fail "... which blocks" reg lint
expect_eq "... and those records can be listed by it" "TODO-0003" "$(ids --area licensing)"
reg set 0003 --area product >/dev/null 2>&1
reg set 0002 --area product >/dev/null 2>&1
python3 - "$ADR" <<'PY'
import sys
p = sys.argv[1]
text = open(p, encoding="utf-8").read()
assert "area: product\n" in text
open(p, "w", encoding="utf-8").write(text.replace("area: product\n", "area: gone\n"))
PY
expect_eq "a closed record is held to the list too" "unknown-area" "$(rules)"

test_summary
