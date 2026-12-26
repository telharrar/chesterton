#!/usr/bin/env bash
# Description: `reg query` filters compose, and its output modes say what they
# withheld; `reg show --json`; `reg completion`.
#
# The filters used to be mutually exclusive, so "open among the imported" was a
# usage error (TODO-0433); query --json hand-picked eleven keys and dropped
# created, superseded_by and symbols, and show had no JSON at all (TODO-0329's
# query/show half). This suite pins the replacements, and the three refusals
# that keep a filter from answering a typo with a confident empty list: an
# unknown kind, an unknown disposition and a malformed date. `--pattern` is the
# reader the `pattern:` field never had (TODO-0328).
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
REG="$REPO_ROOT/reg.py"
[[ -f "$REG" ]] || { printf 'missing: %s\n' "$REG"; exit 1; }

SANDBOX_ROOT="$(mktemp -d)"
cleanup() { rm -rf "${SANDBOX_ROOT:?}"; return 0; }
trap cleanup EXIT

R="$SANDBOX_ROOT/repo"
mkdir -p "$R/src" "$R/lib"
printf 'x\n' > "$R/src/a.py"; printf 'y\n' > "$R/lib/b.py"
reg() { python3 -B "$REG_CLI" --root "$R" "$@"; }
reg init >/dev/null 2>&1
printf 'allocate_from: local\n' >> "$R/.reg/config"
new() { reg new "$@" >/dev/null 2>&1 || printf 'new failed: %s\n' "$*"; }
new --kind deferred  --title "Open todo in src" --affects src/a.py --disposition open
new --kind deferred  --title "Done todo in lib" --affects lib/b.py --disposition "done" --reopen-when "never"
new --kind fallback  --title "Accepted fallback in src" --affects src/a.py --disposition accepted \
    --reason "the Frobnicator retries" --reopen-when "never"
new --kind decision  --title "Old decision" --affects lib/b.py --disposition accepted
new --kind decision  --title "New decision" --affects lib/b.py --disposition accepted
reg supersede ADR-0004 ADR-0005 >/dev/null 2>&1 || printf 'supersede failed\n'
# Two created dates, so --since and --sort have something to separate.
F1="$(find "$R/docs" -name 'TODO-0001-*.md')"
sed -i 's/^created: .*/created: 2026-01-15/' "$F1"
F5="$(find "$R/docs" -name 'ADR-0005-*.md')"
printf '\nThe body mentions a Quux.\n' >> "$F5"

printf '\n=== filters compose ===\n'
OUT="$(reg query --open --kind TODO --ids)"
expect_eq "--open with --kind" "TODO-0001" "$OUT"
OUT="$(reg query --file src/a.py --disposition accepted --ids)"
expect_eq "--file with --disposition" "FLBK-0003" "$OUT"
OUT="$(reg query --disposition open --disposition "done" --ids | tr '\n' ' ')"
expect_eq "--disposition is repeatable, any of them" "TODO-0001 TODO-0002 " "$OUT"
OUT="$(reg query --open --disposition accepted)"
expect_eq "an empty intersection is said, with every filter named" \
    "no records still needing a decision, disposition accepted" "$OUT"

printf '\n=== --grep ===\n'
expect_eq "matches the reason, case-insensitively" "FLBK-0003" "$(reg query --grep frobnicator --ids)"
expect_eq "matches the body" "ADR-0005" "$(reg query --grep quux --ids)"
expect_eq "matches the title" "ADR-0004" "$(reg query --grep 'old decision' --ids)"
expect_pass "the label names the search" bash -c '[[ "$1" == *"mentioning '"'"'quux'"'"'"* ]]' _ "$(reg query --grep quux)"

printf '\n=== --since, --sort, --reverse, --limit ===\n'
OUT="$(reg query --since 2026-02-01 --ids | tr '\n' ' ')"
expect_pass "--since drops the older record" bash -c '[[ "$1" != *TODO-0001* && "$1" == *TODO-0002* ]]' _ "$OUT"
expect_pass "...and says it is by created date" bash -c '[[ "$1" == *"created on or after 2026-02-01"* ]]' _ \
    "$(reg query --since 2026-02-01)"
reg query --since yesterday >/dev/null 2>&1; RC=$?
expect_eq "a malformed --since is a usage error" "2" "$RC"
OUT="$(reg query --sort created --ids | head -1)"
expect_eq "--sort created puts the oldest first" "TODO-0001" "$OUT"
OUT="$(reg query --sort number --reverse --ids | head -1)"
expect_eq "--reverse" "ADR-0005" "$OUT"
OUT="$(reg query --limit 2 --ids 2>"$SANDBOX_ROOT/err")"
expect_eq "--limit keeps N" "2" "$(grep -c . <<<"$OUT")"
expect_pass "...and says on stderr how many it withheld, for machine output" \
    grep -qx 'reg query: showing 2 of 5 (--limit)' "$SANDBOX_ROOT/err"
expect_pass "...and in the label for human output" \
    bash -c '[[ "$1" == *"(first 2 of 5)"* ]]' _ "$(reg query --limit 2)"
reg query --limit 0 >/dev/null 2>&1; RC=$?
expect_eq "--limit 0 is a usage error" "2" "$RC"

printf '\n=== refusals ===\n'
OUT="$(reg query --disposition acepted 2>&1)"; RC=$?
expect_eq "an unknown disposition is a usage error, not an empty list" "2" "$RC"
expect_pass "...naming the vocabulary" grep -q 'Known: accepted' <<<"$OUT"
reg query --kind NOPE >/dev/null 2>&1; RC=$?
expect_eq "an unknown kind still is too" "2" "$RC"
reg query --json --ids >/dev/null 2>&1; RC=$?
expect_eq "--json with --ids is a usage error" "2" "$RC"
reg query --compact --summary >/dev/null 2>&1; RC=$?
expect_eq "two output modes are a usage error" "2" "$RC"

printf '\n=== --summary ===\n'
OUT="$(reg query --summary)"
expect_pass "open states lead the columns" grep -qE '^ +open +accepted +superseded +done +total$' <<<"$OUT"
expect_pass "a row per kind with its total, '.' for none" grep -qE '^deferred +1 +\. +\. +1 +2$' <<<"$OUT"
expect_pass "the open count" grep -qx '1 open' <<<"$OUT"
OUT="$(reg query --summary --json --kind ADR)"
expect_eq "summary JSON composes with filters" \
    '{"by_kind": {"decision": {"accepted": 1, "superseded": 1}}, "open": 0, "stale": 0, "total": 2}' \
    "$(python3 -c 'import json,sys; print(json.dumps(json.load(sys.stdin), sort_keys=True))' <<<"$OUT")"

printf '\n=== JSON carries every header field ===\n'
KEYS="$(reg query --json --kind ADR | python3 -c 'import json,sys; print(" ".join(sorted(json.load(sys.stdin)[0])))')"
for k in created superseded_by symbols reason reopen_when check open live_risk path; do
    expect_pass "query --json has $k" bash -c '[[ " $1 " == *" $2 "* ]]' _ "$KEYS" "$k"
done
OUT="$(reg query --json --grep 'old decision' | python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["superseded_by"])')"
expect_eq "superseded_by carries the value, so a tool can follow it" "ADR-0005" "$OUT"
OUT="$(reg show ADR-0005 --json | python3 -c 'import json,sys; d=json.load(sys.stdin); print(len(d), d[0]["id"], "Quux" in d[0]["body"])')"
expect_eq "show --json: a list, with the body" "1 ADR-0005 True" "$OUT"

printf '\n=== completion ===\n'
S="$SANDBOX_ROOT/comp.bash"
python3 -B "$REG_CLI" completion bash > "$S"
expect_pass "bash script parses" bash -n "$S"
python3 -B "$REG_CLI" completion zsh > "$SANDBOX_ROOT/comp.zsh"
if command -v zsh >/dev/null; then
    expect_pass "zsh script loads under zsh -f" zsh -fc "source $SANDBOX_ROOT/comp.zsh"
fi
BIN="$SANDBOX_ROOT/bin"; mkdir -p "$BIN"
printf '#!/usr/bin/env bash\nexec python3 -B %q --root %q "$@"\n' "$REG" "$R" > "$BIN/reg"; chmod +x "$BIN/reg"
comp() {  # comp <words...> -> COMPREPLY, space-joined
    PATH="$BIN:$PATH" bash -c 'source "$1"; shift; COMP_WORDS=("$@"); COMP_CWORD=$((${#COMP_WORDS[@]}-1)); _reg; echo "${COMPREPLY[*]}"' _ "$S" "$@"
}
expect_eq "subcommands" "query" "$(comp reg qu)"
expect_eq "a flag the parser has" "--summary" "$(comp reg query --summ)"
expect_eq "choices from the parser" "created" "$(comp reg query --sort cr)"
expect_eq "kinds and prefixes" "TODO" "$(comp reg query --kind TO)"
expect_eq "record ids from the registry" "ADR-0004 ADR-0005" "$(comp reg show ADR)"
expect_eq "past --root" "ADR-0004 ADR-0005" "$(comp reg --root . show ADR)"
expect_eq "nested subcommands" "probe" "$(comp reg tool pro)"
expect_eq "a free-text value offers nothing" "" "$(comp reg query --grep --)"

printf '\n=== --pattern: the other instances of a shape (TODO-0328) ===\n'
new --kind fallback --title "Unknown size read as zero" --affects src/a.py --disposition accepted \
    --reason "r" --reopen-when "never" --pattern P-0003 --pattern-gloss "unknown coerced to a number"
new --kind assumption --title "A default nothing calls" --affects lib/b.py --disposition accepted \
    --reason "r" --reopen-when "never" --pattern P-0001 --pattern-gloss "an unused default"
expect_eq "--pattern returns only the records citing it" "FLBK-0006" \
    "$(reg query --pattern P-0003 --ids | tr '\n' ' ' | sed 's/ $//')"
expect_eq "a bare number is the same id" "FLBK-0006" "$(reg query --pattern 3 --ids)"
expect_eq "repeated, it is any of them" "FLBK-0006 ASMP-0007" \
    "$(reg query --pattern P-0003 --pattern P-0001 --ids | tr '\n' ' ' | sed 's/ $//')"
expect_eq "...and it composes with the other filters" "ASMP-0007" \
    "$(reg query --pattern 1 --pattern 3 --kind ASMP --ids)"
expect_pass "the label carries the pattern's own title, read from the shipped file" \
    bash -c '[[ "$1" == *"citing pattern P-0003 ("*"coerced to a number)"* ]]' _ "$(reg query --pattern 3)"
reg query --pattern bogus >/dev/null 2>&1; RC=$?
expect_eq "a malformed pattern id is a usage error" "2" "$RC"
ERR="$(reg query --pattern P-0099 --ids 2>&1 >/dev/null)"; RC=$?
expect_eq "an id no shipped pattern holds still filters (a newer reg may cite it)" "0" "$RC"
expect_pass "...but says it is not a pattern this reg ships, so a typo is not read as 'no instances'" \
    bash -c '[[ "$1" == *"P-0099 is not a pattern this reg ships"*"P-0001"* ]]' _ "$ERR"

printf '\n=== a record file that cannot be read is named, not dropped in silence ===\n'
# A header with merge-conflict markers left `query --json` printing a shorter
# list at exit 0 with nothing on stderr: a reader took "[]" for "nothing open".
expect_eq "a readable registry says nothing on stderr" "" "$(reg query --json 2>&1 >/dev/null)"
BROKEN="$R/docs/registry/TODO-0099-broken.md"
printf -- '---\nid: TODO-0099\n<<<<<<< HEAD\nkind: deferred\n---\nbody\n' > "$BROKEN"
WHOLE="$(reg query --json 2>/dev/null)"; RC=$?
expect_eq "the exit code stays 0" "0" "$RC"
expect_pass "stdout is still JSON" python3 -c 'import json,sys; json.loads(sys.argv[1])' "$WHOLE"
for mode in --json --ids --summary --open --quiet; do
    ERR="$(reg query "$mode" 2>&1 >/dev/null)"
    expect_pass "$mode counts it and names the file" bash -c \
        '[[ "$1" == "reg query: 1 record file(s) could not be read and are left out; run reg lint:"*"docs/registry/TODO-0099-broken.md: "* ]]' _ "$ERR"
done
mv "$BROKEN" "$SANDBOX_ROOT/"

test_summary
