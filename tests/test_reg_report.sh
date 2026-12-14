#!/usr/bin/env bash
# Description: `reg report --diff REF` and the GitHub Action that posts it
# (ADR-0529).
#
# What is pinned, and why each would be silent when it breaks:
#
#   * NARROWED, NEVER DROPPED: a changed function gets its records; a record
#     about another function in the file is named, not detailed (ADR-0524).
#   * DELETIONS COUNT: a deleted file's records are the ones most likely to need
#     retiring, and git lists no added line for it.
#   * BUDGET NAMES: past the comment budget a record is named, never dropped.
#   * THE ACTION POSTS ONE COMMENT: it edits its own on a later push, never a
#     person's, and a comment it cannot post is a warning, not a red check --
#     while lint's failure IS the job's.
#
# The Action's script runs against a fake `gh` that logs its calls.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"

SANDBOX_ROOT="$(mktemp -d)"
cleanup() { rm -rf "${SANDBOX_ROOT:?}"; return 0; }
trap cleanup EXIT
export PYTHONDONTWRITEBYTECODE=1
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid

REPO="$SANDBOX_ROOT/repo"
mkdir -p "$REPO/src"
git -C "$REPO" init -q -b main
reg() { python3 -B "$REG_CLI" --root "$REPO" "$@"; }
reg init >/dev/null 2>&1 || { printf 'reg init failed\n'; exit 1; }

cat > "$REPO/src/app.py" <<'EOF'
def alpha():
    a = 1
    return a


def beta():
    b = 2
    return b
EOF
printf 'x = 1\n' > "$REPO/src/old.py"
printf 'def gamma():\n    g = 3\n    return g\n' > "$REPO/src/wide.py"
mk() {  # mk <title> <affects> [extra flags...]
    local title="$1" affects="$2"; shift 2
    reg new --kind fallback --title "$title" --disposition accepted \
        --reason 'kept <because> of r' --reopen-when w --affects "$affects" "$@" 2>&1 \
        | sed -n 's/^\([A-Z]*-[0-9]*\) .*/\1/p'
}
FILE_REC="$(mk 'File-wide rule' src/app.py)"
ALPHA="$(mk 'Alpha rule' src/app.py --symbol src/app.py::alpha)"
BETA="$(mk 'Beta rule' src/app.py --symbol src/app.py::beta)"
OLD="$(mk 'Old module rule' src/old.py)"
# wide.py has more file-wide records than a reviewer reads past: they fold.
WIDE=()
for n in 1 2 3 4; do WIDE+=("$(mk "Wide rule $n" src/wide.py)"); done
GAMMA="$(mk 'Gamma rule' src/wide.py --symbol src/wide.py::gamma)"
WIDE_OPEN="$(reg new --kind assumption --title 'Wide open question' --disposition unreviewed --affects src/wide.py \
        --reopen-when w 2>&1 | sed -n 's/^\([A-Z]*-[0-9]*\) .*/\1/p')"
DONE="$(reg new --kind deferred --title 'Finished work' --disposition 'done' --affects src/app.py \
        --reopen-when w 2>&1 | sed -n 's/^\([A-Z]*-[0-9]*\) .*/\1/p')"
expect_pass "the fixture records were written" \
    test -n "$FILE_REC" -a -n "$ALPHA" -a -n "$BETA" -a -n "$OLD" -a -n "$DONE" \
        -a "${#WIDE[@]}" = 4 -a -n "${WIDE[3]}" -a -n "$GAMMA" -a -n "$WIDE_OPEN"
git -C "$REPO" add -A && git -C "$REPO" commit -qm base
BASE="$(git -C "$REPO" rev-parse HEAD)"

printf 'with nothing changed\n'
out="$(reg report --diff "$BASE")"
expect_eq "the report starts with the marker the Action finds it by" \
    "<!-- chesterton:report -->" "$(head -1 <<<"$out")"
expect_pass "...and says no record governs an empty change" grep -q "no record governs" <<<"$out"

printf 'a change inside alpha, a new fallback, a deleted file\n'
cat > "$REPO/src/app.py" <<'EOF'
def alpha():
    a = 1
    try:
        a = int("x")
    except ValueError:
        return 0
    return a


def beta():
    b = 2
    return b
EOF
git -C "$REPO" rm -q src/old.py
printf 'def gamma():\n    g = 4\n    return g\n' > "$REPO/src/wide.py"
out="$(reg report --diff "$BASE")"
section() {  # the lines under one file's heading
    awk -v h="### \`$1\`" 'index($0, h) == 1 {f=1; next} f && /^###/ {exit} f' <<<"$out"
}
app="$(section src/app.py)"
expect_pass "the file heading names the changed lines" grep -q '^### `src/app.py` (lines 3-6)' <<<"$out"
expect_pass "alpha's record is detailed" grep -q "^- \*\*$ALPHA\*\*" <<<"$app"
expect_pass "...and the record naming no symbol" grep -q "^- \*\*$FILE_REC\*\*" <<<"$app"
expect_fail "beta's is not detailed" grep -q "^- \*\*$BETA\*\*" <<<"$app"
expect_pass "...but NAMED as about another function" \
    grep -q "about other functions in this file.*$BETA" <<<"$app"
expect_pass "a done record is listed as settled, not detailed" grep -q "settled: $DONE (done)" <<<"$app"
expect_pass "a reason is escaped, not read as HTML" grep -qF 'kept &lt;because&gt; of r' <<<"$app"
expect_pass "the deleted file has its own heading" grep -q '^### `src/old.py` (deleted)' <<<"$out"
expect_pass "...with its record" grep -q "^- \*\*$OLD\*\*" <<<"$(section src/old.py)"
wide="$(section src/wide.py)"
unfolded="$(sed '/^<details>/,/^<\/details>/d' <<<"$wide")"
expect_pass "past three file-wide records, the one naming the changed function is detailed" \
    grep -q "^- \*\*$GAMMA\*\*" <<<"$unfolded"
expect_pass "...and so is an open record, which still needs a decision" \
    grep -q "^- \*\*$WIDE_OPEN\*\*" <<<"$unfolded"
expect_fail "...but no file-wide accepted record is detailed outside the fold" \
    grep -q "^- \*\*${WIDE[0]}\*\*" <<<"$unfolded"
expect_pass "the fold's summary counts them" \
    grep -q "^<details><summary>4 more record(s) govern all of <code>src/wide.py</code>, not only the changed lines</summary>" <<<"$wide"
expect_pass "...and each is detailed inside it, never dropped" \
    bash -c 'sec="$1"; shift; for id in "$@"; do grep -q "^- \*\*$id\*\*" <<<"$sec" || exit 1; done' \
        _ "$wide" "${WIDE[@]}"
expect_pass "three or fewer file-wide records are not folded" \
    bash -c '! grep -q "<details>" <<<"$1"' _ "$app"
expect_pass "the added fallback is reported with its line and function" \
    grep -q '^- `src/app.py:5` in `alpha`' <<<"$out"
expect_pass "...with the drafted reg new" grep -q "reg new --kind fallback --affects src/app.py --symbol src/app.py::alpha" <<<"$out"
expect_pass "...and the record that already names alpha is pointed at" \
    grep -q "$ALPHA already names this function" <<<"$out"

out="$(reg report --diff "$BASE" --link-base https://example.invalid/o/r/blob/abc)"
expect_pass "--link-base links each record id to its file" \
    grep -qF "[$ALPHA](https://example.invalid/o/r/blob/abc/docs/registry/$ALPHA-" <<<"$out"
out="$(reg report --diff "$BASE" --budget 400)"
expect_pass "past the budget a record is named, not dropped" grep -q "over the comment budget" <<<"$out"
expect_pass "...and the footer counts what was named" grep -q "were named, not detailed" <<<"$out"
reg report --diff no-such-ref >/dev/null 2>&1; rc=$?
expect_eq "an unreadable ref is a usage error" "2" "$rc"
expect_pass "reg report wrote nothing" bash -c "git -C '$REPO' status --porcelain | grep -v '^D  src/old.py\$' | grep -Ev '^ M src/(app|wide).py\$' | grep -q . && exit 1 || exit 0"

printf 'the Action script, with a fake gh\n'
reg lint >/dev/null 2>&1; rc=$?
expect_eq "lint blocks the deleted file while a record still anchors to it" "1" "$rc"
# Retired, as the change would do, so the runs below lint clean.
reg retire "$OLD" >/dev/null 2>&1
expect_pass "...and passes once that record is retired" reg lint
FAKE="$SANDBOX_ROOT/bin"
mkdir -p "$FAKE"
cat > "$FAKE/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_LOG"
for a in "$@"; do case "$a" in body=@*) cp "${a#body=@}" "$GH_LOG.body" ;; esac; done
[[ -n "${FAKE_GH_FAIL-}" && "$*" == *" -X "* ]] && exit 1
[[ "$*" == *"--paginate"* ]] && { [[ -n "${FAKE_GH_EXISTING-}" ]] && printf '%s\n' "$FAKE_GH_EXISTING"; }
exit 0
EOF
chmod 755 "$FAKE/gh"
action() {  # action [VAR=value...] -> stdout+stderr; status in $rc
    env PATH="$FAKE:$PATH" GH_LOG="$SANDBOX_ROOT/gh.log" REG_PY="$REG_CLI" ROOT="$REPO" \
        BASE_SHA="$BASE" HEAD_SHA=abc PR_NUMBER=7 REPO=o/r COMMENT=true LINT=true \
        GH_TOKEN=t GITHUB_STEP_SUMMARY="$SANDBOX_ROOT/summary.md" RUNNER_TEMP="$SANDBOX_ROOT" \
        "$@" bash "$REPO_ROOT/integrations/github/report.sh" 2>&1
}
: > "$SANDBOX_ROOT/gh.log"
out="$(action)"; rc=$?
expect_eq "with no comment yet, it exits with lint's status" "0" "$rc"
expect_pass "...and posts one" grep -q "^api -X POST repos/o/r/issues/7/comments" "$SANDBOX_ROOT/gh.log"
expect_fail "...without warning that it could not" grep -q "::warning" <<<"$out"
expect_eq "...whose body is the report" "<!-- chesterton:report -->" "$(head -1 "$SANDBOX_ROOT/gh.log.body")"
expect_pass "...looking only for a bot's comment that starts with the marker" \
    grep -qF 'select(.user.type == "Bot" and (.body | startswith("<!-- chesterton:report -->")))' "$SANDBOX_ROOT/gh.log"
expect_pass "the report also goes to the job summary" grep -q "^## Chesterton" "$SANDBOX_ROOT/summary.md"
: > "$SANDBOX_ROOT/gh.log"
action FAKE_GH_EXISTING=77 >/dev/null
expect_pass "with its comment already there, it edits that one" \
    grep -q "^api -X PATCH repos/o/r/issues/comments/77" "$SANDBOX_ROOT/gh.log"
expect_fail "...and posts no second" grep -q "POST" "$SANDBOX_ROOT/gh.log"
out="$(action FAKE_GH_FAIL=1)"; rc=$?
expect_eq "a comment it cannot post does not fail the job" "0" "$rc"
expect_pass "...it warns, naming the fork token" grep -q "::warning.*read-only token" <<<"$out"
: > "$SANDBOX_ROOT/gh.log"
action COMMENT=false >/dev/null
expect_pass "comment: false calls gh not at all" test ! -s "$SANDBOX_ROOT/gh.log"
out="$(action BASE_SHA=)"; rc=$?
expect_pass "outside a pull request it says why there is no report" grep -q "::notice.*not a pull_request event" <<<"$out"
expect_eq "...and still lints" "0" "$rc"
printf -- '---\nid: FLBK-9999\n---\n' > "$REPO/docs/registry/FLBK-9999-broken.md"
out="$(action)"; rc=$?
expect_eq "a lint error fails the job" "1" "$rc"
out="$(action LINT=false)"; rc=$?
expect_eq "...unless lint: false" "0" "$rc"
rm "$REPO/docs/registry/FLBK-9999-broken.md"

printf 'the base fetched from origin, in a one-commit-deep clone\n'
git -C "$REPO" add -A && git -C "$REPO" commit -qm change
CLONE="$SANDBOX_ROOT/clone"
git clone -q --depth 1 "file://$REPO" "$CLONE"
expect_fail "the shallow clone lacks the base" git -C "$CLONE" cat-file -e "$BASE^{commit}"
: > "$SANDBOX_ROOT/gh.log"
action ROOT="$CLONE" LINT=false >/dev/null
expect_pass "...and the Action fetched it and reported" \
    grep -q '^- `src/app.py:5` in `alpha`' "$SANDBOX_ROOT/gh.log.body"

printf 'a change that overrides records shows the reason they gave\n'
# What Codex did in the benchmark: change the code and supersede the record.
# The old reason is what a reviewer needs to judge that, and the file section
# names a superseded record only as "settled".
R2="$SANDBOX_ROOT/over"
mkdir -p "$R2/src"
git -C "$R2" init -q -b main
reg2() { python3 -B "$REG_CLI" --root "$R2" "$@"; }
reg2 init >/dev/null 2>&1
printf 'RETRIES = 3\nTIMEOUT = 5\nPOOL = 2\nCACHE = 1\n' > "$R2/src/net.py"
mk2() {  # mk2 <kind> <title> <disposition> <reason> [extra flags...]
    local kind="$1" title="$2" disp="$3" reason="$4"; shift 4
    reg2 new --kind "$kind" --title "$title" --disposition "$disp" --reason "$reason" \
        --reopen-when "the upstream changes" --affects src/net.py "$@" 2>&1 \
        | sed -n 's/^\([A-Z]*-[0-9]*\) .*/\1/p'
}
SUP="$(mk2 decision 'Retries stay at 3' accepted 'A 4th retry gets the client banned for an hour')"
GONE="$(mk2 assumption 'Timeout is 5 s' accepted 'The load balancer drops idle sockets at 6 s')"
EDIT="$(mk2 assumption 'Pool of 2' accepted 'The database allows 2 connections per client')"
OPEN="$(mk2 decision 'Cache size' proposed 'Not decided yet')"
KEPT="$(mk2 assumption 'Untouched rule' accepted 'Nobody changes this one')"
expect_pass "the override fixture records were written" \
    test -n "$SUP" -a -n "$GONE" -a -n "$EDIT" -a -n "$OPEN" -a -n "$KEPT"
git -C "$R2" add -A && git -C "$R2" commit -qm base
B2="$(git -C "$R2" rev-parse HEAD)"
out="$(reg2 report --diff "$B2")"
expect_fail "with no record changed, there is no overrides section" grep -q "overrides" <<<"$out"

printf 'RETRIES = 6\nTIMEOUT = 30\nPOOL = 8\nCACHE = 64\n' > "$R2/src/net.py"
NEW="$(reg2 new --kind decision --title 'Retries go to 6' --disposition accepted \
    --reason 'The user asked for more retries' --reopen-when 'bans appear' \
    --affects src/net.py --supersedes "$SUP" 2>&1 | sed -n 's/^\([A-Z]*-[0-9]*\) .*/\1/p' | head -1)"
reg2 retire "$GONE" >/dev/null 2>&1
reg2 set "$EDIT" --reason 'Connections are cheap now' >/dev/null 2>&1
reg2 set "$OPEN" --disposition accepted --reason 'Decided: 64' >/dev/null 2>&1
expect_pass "the change superseded, retired and edited its records" \
    test -n "$NEW" -a -z "$(find "$R2/docs" -name "$GONE-*")"
out="$(reg2 report --diff "$B2")"
over="$(awk '/^### Records this change overrides/ {f=1; next} f && /^###/ {exit} f' <<<"$out")"
expect_pass "the overrides section comes before the files" \
    bash -c 'awk "/^### Records this change overrides/ {o=NR} /^### \`src\/net.py\`/ {f=NR} END {exit !(o && f && o < f)}" <<<"$1"' _ "$out"
expect_pass "...and counts the three settled records the change overrides" \
    grep -q '^### Records this change overrides (3)' <<<"$out"
expect_pass "a superseded record is named, with what replaced it" \
    grep -q "^- \*\*$SUP\*\* Retries stay at 3: \`accepted\`, now \`superseded\` by $NEW" <<<"$over"
expect_pass "...with the reason it was kept, which the file section no longer shows" \
    grep -q "A 4th retry gets the client banned for an hour" <<<"$over"
expect_pass "...and the reason its replacement gives" \
    grep -q "$NEW says instead.*The user asked for more retries" <<<"$over"
expect_pass "a retired record is named as removed, with its reason" \
    bash -c 'grep -q "^- \*\*$1\*\* Timeout is 5 s: \`accepted\`, now removed" <<<"$2" && grep -q "drops idle sockets at 6 s" <<<"$2"' _ "$GONE" "$over"
expect_pass "an edited reason shows what it said before" \
    bash -c 'grep -q "^- \*\*$1\*\* Pool of 2: its reason was rewritten" <<<"$2" && grep -q "allows 2 connections per client" <<<"$2" && grep -q "Connections are cheap now" <<<"$2"' _ "$EDIT" "$over"
expect_fail "an open record being decided is not an override" grep -q "$OPEN" <<<"$over"
expect_fail "...nor is a record the change did not touch" grep -q "$KEPT" <<<"$over"
expect_fail "...nor the new record" grep -q "^- \*\*$NEW\*\*" <<<"$over"
expect_pass "the summary line points at the section" \
    grep -q "overrides 3 record(s) that were settled" <<<"$out"

printf 'a path the pull request author chose\n'
# A file name is the author's to pick, and it lands in a code span in the
# comment the Action posts (TODO-0586). A backtick must not close the span,
# and nothing in it may be read as HTML.
R3="$SANDBOX_ROOT/hostile"
mkdir -p "$R3/src"
git -C "$R3" init -q -b main
reg3() { python3 -B "$REG_CLI" --root "$R3" "$@"; }
reg3 init >/dev/null 2>&1
HOSTILE='src/a`b<img src=x>.py'
printf 'def f():\n    return 1\n' > "$R3/$HOSTILE"
H_REC="$(reg3 new --kind decision --title 'Hostile file rule' --disposition accepted --reason r \
    --reopen-when w --affects 'src/a*.py' 2>&1 | sed -n 's/^\([A-Z]*-[0-9]*\) .*/\1/p')"
expect_pass "the hostile fixture record was written" test -n "$H_REC"
git -C "$R3" add -A && git -C "$R3" commit -qm base
B3="$(git -C "$R3" rev-parse HEAD)"
printf 'def f():\n    try:\n        return int("x")\n    except ValueError:\n        return 0\n' \
    > "$R3/$HOSTILE"
out="$(reg3 report --diff "$B3")"
expect_pass "the heading fences the path with a longer run of backticks" \
    grep -qF '### ``src/a`b<img src=x>.py`` (lines 2-5)' <<<"$out"
expect_pass "...and the fallback line does too" \
    grep -qF -e '- ``src/a`b<img src=x>.py:4`` in `f`' <<<"$out"
expect_fail "no line opens the path with a single backtick" \
    grep -qE '(^|[^`])`src/a`b' <<<"$out"
code_of() { (cd "$REPO_ROOT" && python3 -B -I -c 'import sys; sys.path.insert(0, "."); from reglib.report import _code; print(_code(sys.argv[1]))' "$1"); }
expect_eq "text that ends in a backtick is padded, as CommonMark strips one space" \
    '`` x` ``' "$(code_of 'x`')"
expect_eq "a line break cannot end the heading" '`a b`' "$(code_of $'a\nb')"
expect_pass "the record under it is still detailed" grep -q "^- \*\*$H_REC\*\*" <<<"$out"

printf 'action.yml\n'
AY="$REPO_ROOT/action.yml"
expect_pass "it runs the shipped script from the action's own checkout" \
    grep -qF 'run: bash "${{ github.action_path }}/integrations/github/report.sh"' "$AY"
expect_pass "...with reg.py from there too, never the workspace" \
    grep -qF 'REG_PY: ${{ github.action_path }}/reg.py' "$AY"
for v in REG_PY ROOT BASE_SHA HEAD_SHA PR_NUMBER REPO COMMENT LINT GH_TOKEN; do
    expect_pass "action.yml sets $v, which the script reads" grep -q "^        $v: " "$AY"
done

test_summary
