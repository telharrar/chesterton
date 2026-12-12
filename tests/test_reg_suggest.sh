#!/usr/bin/env bash
# Description: reg suggest drafts the record a fallback-shaped site is missing,
# and the hook asks for it when an edit adds one (ADR-0525).
#
# reg cannot know WHY a fallback is there; only its author can. So the draft
# fills in what a script knows (kind, file, enclosing function, pattern) and
# leaves the reason as a placeholder, and the hook asks at the one moment the
# author is certainly the reader: right after the edit that wrote it. What is
# pinned, and why each would be silent when it breaks:
#
#   * THE DRAFT RUNS: the printed command, placeholders filled, writes a record
#     lint accepts. A draft that does not parse is a chore, not a shortcut.
#   * ONLY WHAT IS UNRECORDED: a line carrying an @reg marker is not drafted,
#     and a record already naming the function is pointed at, not duplicated.
#   * ONLY WHAT THIS EDIT ADDED: the hook asks about the lines the Edit wrote,
#     never the rest of the file, and never on a Write it cannot place.
#   * ONCE: a site asked about is not asked about again in the session, and an
#     over-budget hook still says the sites exist.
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
export PYTHONDONTWRITEBYTECODE=1
export REG_HOOK_NO_DEDUP=1
# The session state lives here, not in the runner's: a second run would
# otherwise find the first one's "already asked".
export XDG_RUNTIME_DIR="$SANDBOX_ROOT/run"
mkdir -p "$XDG_RUNTIME_DIR"

REPO="$SANDBOX_ROOT/repo"
mkdir -p "$REPO/src"
reg() { python3 -B "$REG_CLI" --root "$REPO" "$@"; }
git -C "$REPO" init -q
reg init >/dev/null 2>&1 || { printf 'reg init failed\n'; exit 1; }

cat > "$REPO/src/svc.py" <<'EOF'
import json

LIMIT = int(os.environ.get("LIMIT") or 0)


def load(path):
    try:
        with open(path) as fh:
            return json.load(fh)
    except OSError:
        return {}


class Cache:
    def get(self, key):
        try:
            return self.store[key]
        except KeyError:
            return None


def clean():
    return 1
EOF
cat > "$REPO/src/run.sh" <<'EOF'
#!/usr/bin/env bash
main() {
    cfg="${CFG:-default}"
    echo "$cfg"
}
EOF
printf 'x = y or 0\n' > "$REPO/src/marked.py"
printf 'x = y or 0  # @reg 0001\n' >> "$REPO/src/marked.py"

printf 'reg suggest\n'
out="$(reg suggest 2>&1)"; rc=$?
expect_pass "exits 0 with sites to report" test "$rc" -eq 0
expect_pass "drafts load with its symbol" \
    grep -qF -- "--symbol src/svc.py::load" <<<"$out"
expect_pass "names a method by its class" \
    grep -qF -- "--symbol src/svc.py::Cache.get" <<<"$out"
expect_pass "names a shell function" \
    grep -qF -- "--symbol src/run.sh::main" <<<"$out"
expect_pass "carries the shipped pattern a rule cites" \
    grep -qF -- "--pattern P-0001" <<<"$out"
expect_pass "a module-level site is drafted without a symbol" \
    bash -c 'grep -A3 "^src/svc.py:3" <<<"$1" | grep -F "reg new" | grep -vqF -- "--symbol"' _ "$out"
expect_fail "a line carrying an @reg marker is not drafted" \
    grep -q "src/marked.py:2" <<<"$out"
expect_pass "...while its unmarked neighbour is" grep -q "src/marked.py:1" <<<"$out"
expect_pass "says how to mark the line" grep -qF "# @reg <its number>" <<<"$out"
expect_pass "ends with a count" grep -q "^reg suggest: 5 unrecorded" <<<"$out"

out="$(reg suggest src/svc.py)"
expect_fail "a named path limits the drafts" grep -q "src/run.sh" <<<"$out"

json="$(reg suggest --json src/svc.py)"
expect_pass "--json lists one draft per function" \
    test "$(jq '.drafts | length' <<<"$json")" -eq 3
expect_pass "...each with its lines and command" \
    test "$(jq -r '.drafts[] | select(.symbol == "load") | .lines[0]' <<<"$json")" = 10

printf 'import sys\nif sys.version_info >= (3,):\n    def compat():\n        return x or 0\n' \
    > "$REPO/src/cond.py"
cmd="$(reg suggest --json src/cond.py | jq -r '.drafts[0].command')"
expect_pass "a def inside an if is named bare, which an anchor resolves at any depth" \
    grep -qF -- "--symbol src/cond.py::compat " <<<"$cmd"

printf '#!/usr/bin/env bash\nsetup() {\n    a="${A:-x}"\n}\nb="${B:-y}"\n' > "$REPO/src/tail.sh"
tail_json="$(reg suggest --json src/tail.sh)"
expect_pass "a site inside a shell function is credited to it" \
    test "$(jq -r '.drafts[] | select(.lines[0] == 3) | .symbol' <<<"$tail_json")" = setup
expect_pass "...and top-level code after its closing brace is not" \
    test "$(jq -r '.drafts[] | select(.lines[0] == 5) | .symbol' <<<"$tail_json")" = null

printf 'the draft runs\n'
cmd="$(jq -r '.drafts[] | select(.symbol == "load") | .command' <<<"$json")"
cmd="${cmd//<what it falls back to, and when>/load returns an empty dict when the file is unreadable}"
cmd="${cmd//<why failing loudly here would be worse>/first run has no file}"
cmd="${cmd//<what would make this fallback wrong>/a caller must tell missing from empty}"
id="$(eval "reg${cmd#reg}" 2>&1 | sed -n 's/^\(FLBK-[0-9]*\) .*/\1/p')"
expect_pass "the filled-in command writes a record" test -n "$id"
expect_pass "...that lint accepts" bash -c "python3 -B '$REG_CLI' --root '$REPO' lint >/dev/null"

out="$(reg suggest src/svc.py)"
expect_pass "a function a record already names is pointed at, not re-drafted" \
    grep -q "$id already names load" <<<"$out"

printf 'clean and --diff\n'
git -C "$REPO" add -A >/dev/null
git -C "$REPO" -c user.name=t -c user.email=t@t commit -qm base
out="$(reg suggest --diff HEAD)"; rc=$?
expect_pass "nothing added since HEAD says so" grep -q "no unrecorded fallback-shaped sites" <<<"$out"
expect_pass "...and exits 0" test "$rc" -eq 0
printf 'def later():\n    return z or 0\n' >> "$REPO/src/svc.py"
out="$(reg suggest --diff HEAD)"
expect_pass "--diff drafts the added site" grep -qF -- "--symbol src/svc.py::later" <<<"$out"
expect_fail "...and none of the old ones" grep -qF -- "src/svc.py::Cache.get" <<<"$out"

# hook_edit <file> <new_string> [tool] -> the additionalContext
hook_edit() {
    local file="$1" new="$2" tool="${3:-Edit}"
    jq -cn --arg f "$REPO/$file" --arg n "$new" --arg t "$tool" '{
        hook_event_name: "PostToolUse", session_id: "s1", tool_name: $t,
        tool_input: {file_path: $f, old_string: "x", new_string: $n, content: $n}}' \
        | reg hook "${@:4}" | jq -r '.hookSpecificOutput.additionalContext // ""'
}

printf 'the hook asks\n'
out="$(hook_edit src/svc.py '        except KeyError:
            return None')"
expect_pass "an edit adding a fallback asks for its record" \
    grep -q "This edit added 1 fallback-shaped line" <<<"$out"
expect_pass "...names the function" grep -q "line 18, in Cache.get" <<<"$out"
expect_pass "...and drafts the command" grep -qF -- "--symbol src/svc.py::Cache.get" <<<"$out"
expect_fail "...and asks about nothing else in the file" grep -q "line 3," <<<"$out"
expect_pass "a file with no records still gets asked" \
    grep -q "fallback-shaped" <<<"$(hook_edit src/run.sh '    cfg="${CFG:-default}"')"
expect_fail "...without claiming a recorded decision is above it" \
    grep -q "These are recorded decisions" <<<"$(hook_edit src/run.sh '    cfg="${CFG:-default}"')"
expect_fail "an edit adding no fallback asks nothing" \
    grep -q "fallback-shaped" <<<"$(hook_edit src/svc.py 'def clean():')"
expect_fail "a marked line asks nothing" \
    grep -q "fallback-shaped" <<<"$(hook_edit src/marked.py 'x = y or 0  # @reg 0001')"
expect_fail "a Write asks nothing" \
    grep -q "fallback-shaped" <<<"$(hook_edit src/run.sh 'anything' Write)"
out="$(hook_edit src/svc.py '        except KeyError:
            return None' Edit --budget 50)"
expect_pass "over budget, the sites are still named in one line" \
    grep -q "reg suggest src/svc.py drafts the records" <<<"$out"

unset REG_HOOK_NO_DEDUP
first="$(hook_edit src/run.sh '    cfg="${CFG:-default}"')"
second="$(hook_edit src/run.sh '    cfg="${CFG:-default}"')"
expect_pass "with dedup on, the first edit asks" grep -q "fallback-shaped" <<<"$first"
expect_fail "...and the same site is not asked about twice" grep -q "fallback-shaped" <<<"$second"
export REG_HOOK_NO_DEDUP=1

printf '# scan_exclude\nscan_exclude: ["src/run.sh"]\n' >> "$REPO/.reg/config"
expect_fail "a scan-excluded file asks nothing" \
    grep -q "fallback-shaped" <<<"$(hook_edit src/run.sh '    cfg="${CFG:-default}"')"

test_summary
