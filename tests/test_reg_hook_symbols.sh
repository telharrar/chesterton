#!/usr/bin/env bash
# Description: a record that names a symbol reaches an edit only when the edit
# touches that symbol (ADR-0524).
#
# The hook delivered every record on a file to every edit of it, so an edit to
# one function of a 41-record file rotated through records about the other 40.
# A record that names `path::symbol` is now delivered for an edit of that path
# only when the edited lines overlap the symbol's definition. What is pinned,
# and why each would be silent when it breaks:
#
#   * NARROWING: an edit inside one function delivers that function's record,
#     not its neighbour's, and still delivers every record that names no
#     symbol in the file.
#   * EXISTENCE: a narrowed-out record is still NAMED, never silently dropped;
#     a reader who cannot see a record exists asserts the opposite of it.
#   * UNSURE MEANS DELIVER: a Write, an edit whose text is not found exactly
#     once, a file that does not parse, a language with no resolver, a symbol
#     the file no longer defines -- each falls back to the whole file. The
#     failure this guards is the hook going quiet on a guess.
#
# Every probe runs against a scratch repository under one mktemp -d removed by
# one EXIT trap (ADR-0236).
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
command -v jq >/dev/null || { printf 'FAIL jq is required for this suite\n'; exit 1; }

SANDBOX_ROOT="$(mktemp -d)"
cleanup() { rm -rf "${SANDBOX_ROOT:?}"; return 0; }
trap cleanup EXIT
# The hook's state and error log, which otherwise land in the user's own.
export XDG_RUNTIME_DIR="$SANDBOX_ROOT/run"; mkdir -m 700 "$XDG_RUNTIME_DIR"
export PYTHONDONTWRITEBYTECODE=1
# No dedup: every probe asks the question afresh.
export REG_HOOK_NO_DEDUP=1

REPO="$SANDBOX_ROOT/repo"
mkdir -p "$REPO/src"
reg() { python3 -B "$REG_CLI" --root "$REPO" "$@"; }
reg init >/dev/null 2>&1 || { printf 'reg init failed\n'; exit 1; }

cat > "$REPO/src/app.py" <<'EOF'
import functools


def alpha():
    a = 1
    return a


@functools.lru_cache()
def beta():
    b = 2
    return b


class Gamma:
    def run(self):
        return "run"

    def stop(self):
        return "stop"
EOF
cat > "$REPO/src/tool.sh" <<'EOF'
#!/usr/bin/env bash
setup() {
    echo setting-up
}

function teardown {
    echo tearing-down
}
EOF
printf 'alpha\nbeta\n' > "$REPO/src/notes.txt"

mk() {  # mk <title> <affects> [extra flags...]
    local title="$1" affects="$2"; shift 2
    reg new --kind fallback --title "$title" --disposition accepted --reason r \
        --reopen-when w --affects "$affects" "$@" 2>&1 | sed -n 's/^\([A-Z]*-[0-9]*\) .*/\1/p'
}
FILE_REC="$(mk 'File-wide rule' src/app.py)"
ALPHA="$(mk 'Alpha rule' src/app.py --symbol src/app.py::alpha)"
BETA="$(mk 'Beta rule' src/app.py --symbol src/app.py::beta)"
RUN="$(mk 'Run rule' src/app.py --symbol src/app.py::Gamma.run)"
SETUP="$(mk 'Setup rule' src/tool.sh --symbol src/tool.sh::setup)"
TEARDOWN="$(mk 'Teardown rule' src/tool.sh --symbol src/tool.sh::teardown)"
NOTES="$(mk 'Notes rule' src/notes.txt --symbol src/notes.txt::alpha)"
expect_pass "the fixture records were written" \
    test -n "$FILE_REC" -a -n "$ALPHA" -a -n "$BETA" -a -n "$RUN" -a -n "$SETUP" -a -n "$TEARDOWN" -a -n "$NOTES"

# hook_edit <file> <new_string> [tool] [replace_all] -> the additionalContext
hook_edit() {
    local file="$1" new="$2" tool="${3:-Edit}" all="${4:-false}"
    jq -cn --arg f "$REPO/$file" --arg n "$new" --arg t "$tool" --argjson a "$all" '{
        hook_event_name: "PostToolUse", session_id: "s1", tool_name: $t,
        tool_input: {file_path: $f, old_string: "x", new_string: $n, replace_all: $a,
                     content: $n}}' \
        | reg hook | jq -r '.hookSpecificOutput.additionalContext // ""'
}
detailed() {  # detailed <output> <id>: the record has its own detail line
    grep -q "^- $2 " <<<"$1"
}

printf 'narrowing, Python\n'
out="$(hook_edit src/app.py '    a = 1')"
expect_pass "an edit inside alpha details alpha's record" detailed "$out" "$ALPHA"
expect_pass "...and the record naming no symbol" detailed "$out" "$FILE_REC"
expect_fail "...but not beta's" detailed "$out" "$BETA"
expect_fail "...nor Gamma.run's" detailed "$out" "$RUN"
expect_pass "...and still NAMES the ones about other symbols" \
    grep -q "other symbols in this file.*$BETA" <<<"$out"
out="$(hook_edit src/app.py '@functools.lru_cache()')"
expect_pass "a decorator line belongs to its function" detailed "$out" "$BETA"
expect_fail "...not to the one above it" detailed "$out" "$ALPHA"
out="$(hook_edit src/app.py '        return "run"')"
expect_pass "Class.method narrows to the method" detailed "$out" "$RUN"
out="$(hook_edit src/app.py '        return "stop"')"
expect_fail "...and a sibling method is outside it" detailed "$out" "$RUN"
out="$(hook_edit src/app.py 'import functools')"
expect_pass "an edit outside every function still gets the file-wide record" detailed "$out" "$FILE_REC"
expect_fail "...and none of the symbol records" detailed "$out" "$ALPHA"

printf 'narrowing, shell\n'
out="$(hook_edit src/tool.sh '    echo setting-up')"
expect_pass "an edit inside setup() details its record" detailed "$out" "$SETUP"
expect_fail "...not teardown's" detailed "$out" "$TEARDOWN"
out="$(hook_edit src/tool.sh '    echo tearing-down')"
expect_pass "the keyword form 'function teardown {' resolves too" detailed "$out" "$TEARDOWN"
expect_fail "...and excludes setup" detailed "$out" "$SETUP"
out="$(hook_edit src/tool.sh '#!/usr/bin/env bash')"
expect_fail "an edit touching no symbol details none of them" detailed "$out" "$SETUP"
expect_pass "...but names them all" grep -q "other symbols in this file.*$SETUP.*$TEARDOWN\|other symbols in this file.*$TEARDOWN.*$SETUP" <<<"$out"
expect_fail "...without claiming the pointer is a recorded decision" \
    grep -q "These are recorded decisions" <<<"$out"
unset REG_HOOK_NO_DEDUP
hook_edit src/tool.sh '#!/usr/bin/env bash' >/dev/null
out="$(hook_edit src/tool.sh '    echo setting-up')"
expect_pass "with dedup on, a pointer-only edit does not seal the next one" detailed "$out" "$SETUP"
export REG_HOOK_NO_DEDUP=1

printf 'unsure means deliver\n'
out="$(hook_edit src/app.py 'anything' Write)"
expect_pass "a Write delivers every record on the file" detailed "$out" "$BETA"
expect_pass "...alpha's too" detailed "$out" "$ALPHA"
out="$(hook_edit src/app.py 'return')"
expect_pass "text found more than once delivers everything" detailed "$out" "$BETA"
expect_pass "...alpha's too" detailed "$out" "$ALPHA"
out="$(hook_edit src/app.py 'not in the file at all')"
expect_pass "text not found delivers everything" detailed "$out" "$BETA"
out="$(hook_edit src/app.py '')"
expect_pass "a deletion (empty new_string) delivers everything" detailed "$out" "$BETA"
out="$(hook_edit src/app.py '    a = 1' Edit true)"
expect_pass "replace_all narrows over every occurrence" detailed "$out" "$ALPHA"
expect_fail "...and only those" detailed "$out" "$BETA"
out="$(hook_edit src/notes.txt 'beta')"
expect_pass "a language with no resolver delivers everything" detailed "$out" "$NOTES"
cp "$REPO/src/app.py" "$SANDBOX_ROOT/app.py.bak"
printf 'def broken(:\n' >> "$REPO/src/app.py"
out="$(hook_edit src/app.py '    a = 1')"
expect_pass "a file that does not parse delivers everything" detailed "$out" "$BETA"
cp "$SANDBOX_ROOT/app.py.bak" "$REPO/src/app.py"
python3 -c 'import sys; open(sys.argv[1], "a").write("deep = " + "1+" * 200000 + "1\n")' "$REPO/src/app.py"
out="$(hook_edit src/app.py '    a = 1')"
expect_pass "a file too deep for the parser delivers everything" detailed "$out" "$BETA"
# Before 3.12 that parse SEGFAULTS rather than raising, so this also pins that
# the parser is never handed the file there.
expect_pass "...and lint does not block the anchors into it" \
    bash -c "python3 -B '$REG_CLI' --root '$REPO' lint >/dev/null 2>&1"
cp "$SANDBOX_ROOT/app.py.bak" "$REPO/src/app.py"
sed -i 's/def beta/def beta_renamed/' "$REPO/src/app.py"
out="$(hook_edit src/app.py '    a = 1')"
expect_pass "a symbol the file no longer defines is delivered" detailed "$out" "$BETA"
expect_fail "...while a resolved neighbour still narrows" detailed "$out" "$RUN"
cp "$SANDBOX_ROOT/app.py.bak" "$REPO/src/app.py"

printf 'prompts stay file-level\n'
out="$(jq -cn --arg c "$REPO" '{hook_event_name: "UserPromptSubmit", session_id: "s1",
        cwd: $c, prompt: "look at src/app.py"}' \
    | reg hook | jq -r '.hookSpecificOutput.additionalContext // ""')"
expect_pass "a prompt naming the file details every record" detailed "$out" "$BETA"
expect_pass "...alpha's too" detailed "$out" "$ALPHA"

printf "one file's records never reach a call about another\n"
# The hook's output lands in an agent's transcript, so a record about a file
# the call did not name is disclosure, not just noise (TODO-0585). Absent means
# not even NAMED: the pointer lines carry ids too.
APP_IDS=("$FILE_REC" "$ALPHA" "$BETA" "$RUN")
names_none() {  # names_none <output> <id>...: no id appears anywhere in it
    local text="$1"; shift
    local id
    for id in "$@"; do
        if grep -qw -- "$id" <<<"$text"; then printf 'names %s\n' "$id"; return 1; fi
    done
}
out="$(hook_edit src/app.py '    a = 1')"
expect_fail "the check sees app.py's ids in an edit of app.py, so it can fail" \
    names_none "$out" "${APP_IDS[@]}"
out="$(hook_edit src/tool.sh '    echo setting-up')"
expect_pass "an edit of tool.sh gets tool.sh's record" detailed "$out" "$SETUP"
expect_pass "...and names nothing recorded against app.py" names_none "$out" "${APP_IDS[@]}" "$NOTES"
out="$(hook_edit src/tool.sh 'anything' Write)"
expect_pass "a Write of tool.sh, which delivers the whole file, names nothing of app.py's" \
    names_none "$out" "${APP_IDS[@]}" "$NOTES"
printf 'x = 1\n' > "$REPO/src/bare.py"
out="$(hook_edit src/bare.py 'x = 1')"
expect_eq "an edit of a file no record governs says nothing" "" "$out"
out="$(jq -cn --arg c "$REPO" '{hook_event_name: "UserPromptSubmit", session_id: "s1",
        cwd: $c, prompt: "look at src/tool.sh"}' \
    | reg hook | jq -r '.hookSpecificOutput.additionalContext // ""')"
expect_pass "a prompt naming tool.sh gets its records" detailed "$out" "$TEARDOWN"
expect_pass "...and names nothing recorded against app.py" names_none "$out" "${APP_IDS[@]}" "$NOTES"

printf 'query stays file-level\n'
expect_pass "reg query --file lists every record on the file" \
    bash -c "python3 -B '$REG_CLI' --root '$REPO' query --file src/app.py | grep -q '$BETA'"

test_summary
