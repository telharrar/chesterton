#!/usr/bin/env bash
# Description: `reg set` -- changing an existing record (TODO-0429).
#
# Before `set`, every close was a hand edit, so the rules `reg new` enforces
# per disposition -- `done` needs a falsifier, `wontfix` a reason -- held at
# creation and never again. The headline case is the one validate() alone
# cannot catch: an open deferral's `reopen_when` says how to CLOSE it, and
# carried into `done` it passes every structural check while being the wrong
# falsifier. So a close must be handed its required fields, or name the ones
# it keeps with --keep.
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

# A fresh registry holding one open deferral (0001) and one accepted decision (0002).
fresh() {
    D="$(mktemp -d "$SANDBOX/repo.XXXXXX")"
    mkdir -p "$D/src"; : > "$D/src/a.py"; : > "$D/src/b.py"
    reg init >/dev/null 2>&1
    reg new --kind deferred --title 'Cache is never pruned' --affects 'src/a.py' \
        --disposition open --reopen-when 'Closed when the cache is pruned.' \
        --body 'The body, written by hand.' >/dev/null 2>&1
    reg new --kind decision --title 'Use a cache' --affects 'src/a.py' \
        --disposition accepted >/dev/null 2>&1
    TODO="$(ls "$D"/docs/registry/TODO-0001-*.md)"
}
field() { sed -n "s/^$1: //p" "$TODO"; }
# A refusal is exit 1 with reg's own message -- NOT any failure. A bare
# expect_fail also passes when `set` does not exist at all (argparse exits 2),
# which made 26 of these rows green against the code before the command.
refused() {
    local out rc
    out="$(reg "$@" 2>&1)"; rc=$?
    [[ $rc -eq 1 ]] && grep -q '^reg: ' <<<"$out"
}

printf 'the command exists\n'
fresh
expect_pass "reg set --help answers (TODO-0429's check)" reg set --help

printf 'closing a deferral\n'
fresh
expect_pass "a close with no --reopen-when is refused" refused set 0001 --disposition 'done'
expect_eq "... and the record is untouched" "open" "$(field disposition)"
err="$(reg set 0001 --disposition 'done' 2>&1)"
expect_pass "... naming the missing field and the value it would have inherited" \
    grep -q "needs 'reopen_when'.*Closed when the cache is pruned.*--keep reopen_when" <<<"$err"
expect_pass "a close with a fresh falsifier is written" \
    reg set TODO-0001 --disposition 'done' --reopen-when 'The cache grows unbounded again.' \
        --check 'test -d cache' --add-affects 'src/b.py' --append-body $'## Closed\n\nPruned.'
expect_eq "the disposition moved" "done" "$(field disposition)"
expect_eq "the falsifier is the new one" "The cache grows unbounded again." "$(field reopen_when)"
expect_eq "the check was written" "test -d cache" "$(field check)"
expect_pass "the new anchor was appended" grep -qx '  - src/b.py' "$TODO"
expect_pass "the old anchor is still there" grep -qx '  - src/a.py' "$TODO"
expect_pass "the body kept its prose" grep -qx 'The body, written by hand.' "$TODO"
expect_pass "... and gained the section" grep -qx '## Closed' "$TODO"
expect_eq "the title and created date are untouched" "Cache is never pruned" "$(field title)"
expect_pass "the result lints clean" reg lint

printf 'keeping a value on purpose\n'
fresh
expect_pass "--keep lets the held falsifier stand" reg set 0001 --disposition 'done' --keep reopen_when
expect_eq "... and it does" "Closed when the cache is pruned." "$(field reopen_when)"
fresh
expect_pass "--keep without a disposition change is refused" refused set 0001 --reason x --keep reopen_when
expect_pass "--keep of a field the record lacks is refused" \
    refused set 0001 --disposition wontfix --keep reason

printf 'the rules of the target disposition\n'
fresh
expect_pass "wontfix without --reason is refused" refused set 0001 --disposition wontfix
expect_pass "wontfix with --reason is written" reg set 0001 --disposition wontfix --reason 'Not worth it.'
fresh
expect_pass "a disposition the kind lacks is refused" refused set 0001 --disposition accepted
expect_pass "an empty value is refused, not written blank" refused set 0001 --reason ''
expect_pass "unsetting a field the record lacks is refused" refused set 0001 --unset owner
reg set 0001 --disposition 'done' --keep reopen_when >/dev/null
expect_pass "unsetting the falsifier a done record requires is refused" \
    refused set 0001 --unset reopen_when
fresh
expect_pass "a title cannot be set (it names the file)" \
    grep -q "unrecognized arguments: --title" <<<"$(reg set 0001 --title x 2>&1)"
expect_pass "an anchor already present is refused" refused set 0001 --add-affects 'src/a.py'
expect_pass "a malformed --since is refused" refused set 0001 --since yesterday

printf 'supersession is not a field set can write\n'
fresh
expect_pass "moving to superseded is refused" refused set 0002 --disposition superseded
expect_pass "... and names reg supersede" \
    grep -q 'use `reg supersede' <<<"$(reg set 0002 --disposition superseded 2>&1)"
expect_pass "--superseded-by is not a set flag" \
    grep -q "unrecognized arguments: --superseded-by" <<<"$(reg set 0002 --superseded-by ADR-0001 2>&1)"

printf 'addressing\n'
fresh
expect_pass "a prefix that disagrees with the record is refused" refused set ADR-0001 --reason x
expect_pass "an unknown number is refused" refused set 0042 --reason x
expect_pass "nothing to change is a usage error" \
    grep -q "nothing to change" <<<"$(reg set 0001 2>&1)"
cp "$TODO" "$D/docs/registry/TODO-0001-duplicate.md"
expect_pass "a number held twice is refused" refused set 0001 --reason x
rm -f "$D/docs/registry/TODO-0001-duplicate.md"

printf 'dry run\n'
fresh
before="$(cat "$TODO")"
out="$(reg set 0001 --disposition 'done' --reopen-when 'Regrows.' --dry-run)"
expect_pass "--dry-run prints a diff" grep -q '^+disposition: done' <<<"$out"
expect_eq "--dry-run writes nothing" "$before" "$(cat "$TODO")"

printf 'the change function refuses everything at once\n'
expect_eq "every problem is reported, not only the first" 2 \
    "$(reg set 0001 --disposition wontfix --unset owner 2>&1 | grep -c '^  ')"

# A body is corrected by an exact match found once, never rewritten whole
# (ADR-0522): small enough that the diff shows what changed.
printf 'correcting the body\n'
fresh
expect_pass "--replace-body swaps one exact match" \
    reg set 0001 --replace-body 'written by hand' 'written by a person'
expect_pass "... and the body says the new text" grep -qx 'The body, written by a person.' "$TODO"
expect_fail "... and the old text is gone" grep -q 'written by hand' "$TODO"
expect_pass "... and the change is dated" test -n "$(field updated)"
expect_pass "... and the result lints clean" reg lint
fresh
before="$(cat "$TODO")"
expect_pass "a text the body does not hold is refused" refused set 0001 --replace-body 'nowhere' 'x'
expect_pass "... saying so" \
    grep -q "not in the body" <<<"$(reg set 0001 --replace-body nowhere x 2>&1)"
expect_pass "a header value is out of reach" refused set 0001 --replace-body 'Cache is never pruned' 'x'
expect_pass "an empty OLD is refused" refused set 0001 --replace-body '' 'x'
expect_pass "a correction that leaves the body blank is refused" \
    refused set 0001 --replace-body 'The body, written by hand.' ''
expect_eq "... and none of them touched the record" "$before" "$(cat "$TODO")"
reg set 0001 --append-body 'The body, again.' >/dev/null
before="$(cat "$TODO")"
expect_pass "a text found twice is refused" refused set 0001 --replace-body 'The body' 'A body'
expect_pass "... asking for more of it" \
    grep -q "2 times.*longer" <<<"$(reg set 0001 --replace-body 'The body' 'A body' 2>&1)"
expect_eq "... and the record is untouched" "$before" "$(cat "$TODO")"
expect_pass "NEW may be empty, deleting the text" reg set 0001 --replace-body $'\n\nThe body, again.' ''
expect_fail "... and it is gone" grep -q 'again' "$TODO"
fresh
expect_pass "--replace-body repeats, applied in order" \
    reg set 0001 --replace-body 'written' 'typed' --replace-body 'typed by hand' 'typed by a person'
expect_pass "... each seeing the one before" grep -qx 'The body, typed by a person.' "$TODO"
fresh
before="$(cat "$TODO")"
out="$(reg set 0001 --replace-body 'hand' 'a person' --dry-run)"
expect_pass "--dry-run prints the body change" grep -qx '+The body, written by a person.' <<<"$out"
expect_eq "... and writes nothing" "$before" "$(cat "$TODO")"
expect_pass "a title still cannot be given" \
    grep -q "unrecognized arguments: --title" <<<"$(reg set 0001 --title x 2>&1)"

# Anchors change one named anchor at a time, never as a whole list (ADR-0522).
# A function renamed in place is a blocking bad-symbol that reanchor, which
# follows file renames only, cannot repair; this is the command that does.
printf 'symbols and affects\n'
fresh
printf 'def load():\n    pass\n\ndef parse():\n    pass\n' > "$D/src/a.py"
ADR="$(ls "$D"/docs/adr/ADR-0002-*.md)"
expect_pass "--add-symbol writes a symbol that resolves" reg set 0002 --add-symbol 'src/a.py::load'
expect_pass "... into the symbols list" grep -qx '  - src/a.py::load' "$ADR"
expect_pass "... dated" grep -q '^updated: ' "$ADR"
expect_pass "... and the result lints clean" reg lint
before="$(cat "$ADR")"
expect_pass "a symbol that does not resolve is refused" refused set 0002 --add-symbol 'src/a.py::gone'
expect_pass "... saying why" grep -q "defines no 'gone'" <<<"$(reg set 0002 --add-symbol 'src/a.py::gone' 2>&1)"
expect_pass "a symbol already there is refused" refused set 0002 --add-symbol 'src/a.py::load'
expect_pass "dropping a symbol the record lacks is refused" refused set 0002 --drop-symbol 'src/a.py::parse'
expect_pass "a symbol both added and dropped is refused" \
    refused set 0002 --add-symbol 'src/a.py::parse' --drop-symbol 'src/a.py::parse'
expect_eq "... and none of them touched the record" "$before" "$(cat "$ADR")"
sed -i 's/def load/def read/' "$D/src/a.py"
expect_fail "a function renamed in place breaks the anchor" reg lint
expect_pass "... and lint names the reg set repair" grep -q -- '--drop-symbol OLD --add-symbol NEW' <<<"$(reg lint 2>&1)"
expect_pass "drop and add in one call carry it across" \
    reg set 0002 --drop-symbol 'src/a.py::load' --add-symbol 'src/a.py::read'
expect_pass "... the new name is written" grep -qx '  - src/a.py::read' "$ADR"
expect_fail "... the old one is gone" grep -q 'src/a.py::load' "$ADR"
expect_pass "... and lint is clean again" reg lint
err="$(reg set 0002 --drop-symbol 'src/a.py::read' 2>&1 >/dev/null)"
expect_fail "dropping the last symbol removes the field" grep -q '^symbols:' "$ADR"
expect_pass "... and a dropped anchor is named on stderr" grep -q "no longer anchored to src/a.py::read" <<<"$err"
expect_pass "... and the result lints clean" reg lint

fresh
reg set 0001 --add-affects 'src/b.py' >/dev/null
expect_pass "--drop-affects removes one glob" reg set 0001 --drop-affects 'src/b.py'
expect_fail "... and it is gone" grep -qx '  - src/b.py' "$TODO"
expect_pass "... and the other stays" grep -qx '  - src/a.py' "$TODO"
expect_pass "a glob the record lacks is refused" refused set 0001 --drop-affects 'src/c.py'
expect_pass "dropping the last glob is refused: a record needs one" refused set 0001 --drop-affects 'src/a.py'
expect_pass "a glob both added and dropped is refused" \
    refused set 0001 --add-affects 'src/b.py' --drop-affects 'src/b.py'
expect_pass "drop and add in one call move a glob" \
    reg set 0001 --drop-affects 'src/a.py' --add-affects 'src/*.py'
expect_pass "... to the new one" grep -qx "  - src/\*.py" "$TODO"
expect_fail "... from the old" grep -qx '  - src/a.py' "$TODO"
before="$(cat "$TODO")"
out="$(reg set 0001 --add-affects 'src/a.py' --drop-affects 'src/*.py' --dry-run)"
expect_pass "--dry-run prints the anchor change" grep -qx -- '-  - src/\*.py' <<<"$out"
expect_eq "... and writes nothing" "$before" "$(cat "$TODO")"
expect_pass "a whole symbols list cannot be given" \
    grep -q "unrecognized arguments: --symbols" <<<"$(reg set 0001 --symbols x 2>&1)"

# reg new writes a placeholder line when given no --body. It is reg's text,
# not anyone's claim, so it goes once the body holds text of its own (TODO-0509).
printf "reg's placeholder line\n"
fresh
reg new --kind fallback --title 'Parser returns empty' --affects 'src/b.py' \
    --disposition eliminated >/dev/null 2>&1
F="$(ls "$D"/docs/registry/FLBK-0003-*.md)"
expect_pass "a record made without --body holds the placeholder" grep -q "^TODO: what it turns" "$F"
expect_fail "... which lint accepts: nobody has written a body yet" \
    grep -q 'body-placeholder' <<<"$(reg lint 2>&1)"
reg set 0003 --reason 'Kept for the record.' >/dev/null 2>&1
expect_pass "a field change keeps a placeholder that is the whole body" grep -q "^TODO: what it turns" "$F"
err="$(reg set 0003 --append-body $'## Eliminated\n\nThe parser raises now.' 2>&1 >/dev/null)"
expect_fail "--append-body replaces a body that is only the placeholder" grep -q '^TODO:' "$F"
expect_pass "... keeping the appended text" grep -qx 'The parser raises now.' "$F"
expect_pass "... and says so on stderr" grep -q "placeholder" <<<"$err"
expect_eq "... leaving no blank line above it" "## Eliminated" \
    "$(awk 'f>=2 && NF{print; exit} /^---$/{f++}' "$F")"

# Records written before this: the placeholder already sits above real text.
stale() {  # $1 = the placeholder line
    fresh
    reg new --kind deferred --title 'Index is rebuilt twice' --affects 'src/b.py' \
        --disposition 'done' --reopen-when 'It is rebuilt twice again.' \
        --body "$1"$'\n\n## Closed\n\nRebuilt once now.' >/dev/null 2>&1
    F="$(ls "$D"/docs/registry/TODO-0003-*.md)"
}
stale 'TODO: what is missing, what it blocks, what closing it takes.'
expect_pass "lint names a placeholder above real text" grep -q 'body-placeholder' <<<"$(reg lint 2>&1)"
expect_pass "... as a warning, not an error" reg lint
expect_pass "any reg set change drops it" reg set 0003 --reason 'Rebuilt once.'
expect_fail "... and it is gone" grep -q '^TODO:' "$F"
expect_pass "... and the text below it stays" grep -qx 'Rebuilt once now.' "$F"
expect_fail "... and lint is quiet again" grep -q 'body-placeholder' <<<"$(reg lint 2>&1)"
stale 'TODO: what is missing, what it blocks, what closing it takes.'
expect_pass "--replace-body with an empty NEW removes it too" \
    reg set 0003 --replace-body 'TODO: what is missing, what it blocks, what closing it takes.' ''
expect_eq "... leaving no blank line above the text" "## Closed" \
    "$(awk 'f>=2 && NF{print; exit} /^---$/{f++}' "$F")"
stale 'TODO: what it hides, blast radius, what was done.'
expect_pass "an older reg's placeholder is recognised" grep -q 'body-placeholder' <<<"$(reg lint 2>&1)"
reg set 0003 --reason 'Rebuilt once.' >/dev/null 2>&1
expect_fail "... and dropped" grep -q '^TODO:' "$F"
stale 'TODO: ask whether the index is needed at all.'
expect_fail "a TODO line of the author's own is not a placeholder" \
    grep -q 'body-placeholder' <<<"$(reg lint 2>&1)"
reg set 0003 --reason 'Rebuilt once.' >/dev/null 2>&1
expect_pass "... and is never dropped" grep -qx 'TODO: ask whether the index is needed at all.' "$F"

printf 'a rewrite keeps the body byte for byte\n'
fresh
printf 'page one\fpage two\nuse\xe2\x80\xa8sep\n' >> "$TODO"
body_bytes() { awk 'f>=2 && NF{print} /^---$/{f++}' "$TODO" | od -c; }
before="$(body_bytes)"
reg set 0001 --owner bob >/dev/null 2>&1
expect_eq "a form feed and U+2028 stay what they were" "$before" "$(body_bytes)"

printf 'two rewrites at once\n'
fresh
for i in 1 2 3 4 5 6; do
    reg set 0001 --owner "o$i" >/dev/null 2>&1 &
    reg set 0001 --append-body "note $i" >/dev/null 2>&1 &
    wait
done
expect_eq "no appended note is lost to a concurrent rewrite" "6" "$(grep -c '^note [1-6]$' "$TODO")"

printf 'what a header cannot hold\n'
fresh
expect_pass "a title with a terminal colour code is refused" refused new --kind decision --affects src/a.py \
    --disposition accepted --title $'Use the \e[31mred\e[0m path'
expect_pass "so is a title holding a byte that is not UTF-8" refused new --kind decision \
    --affects src/a.py --disposition accepted --title $'Use the \xff path'
expect_pass "and a reason holding a control character" refused set 0002 --reason $'Fast\x08er'
expect_eq "... and nothing was written" "2" "$(find "$D/docs" -name '*-000[0-9]-*.md' | wc -l)"
reg set 0002 --owner '=' >/dev/null 2>&1
expect_pass "a bare = is quoted, which a YAML reader needs" \
    grep -qx 'owner: "="' "$(ls "$D"/docs/adr/ADR-0002-*.md)"

test_summary
