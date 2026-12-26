#!/usr/bin/env bash
# Description: `reg mcp` serves the registry as read-only MCP tools, and each
# tool answers exactly what its CLI command prints (ADR-0527).
#
# The server is driven by the MCP SDK's own stdio client (tests/_mcp_client.py),
# so what is pinned is what a real client sees. Why each would be silent when
# it breaks:
#
#   * SAME ANSWER: every tool runs the CLI's command function in-process; a
#     tool that drifted from `reg query --file` would tell an agent without
#     hooks something the hook never says.
#   * NARROWING NAMES WHAT IT DROPS: a line range keeps the records about the
#     code on those lines and lists the rest under `elsewhere` (ADR-0524).
#   * READ-ONLY: every tool says so, and a session writes nothing.
#   * NO SDK, ONE COMMAND: without the extra, `reg mcp` says how to install it
#     and every other command still runs.
#
# The SDK half needs `import mcp` in python3. Without it the suite FAILS under
# CI. The suite adapter requires it for verification. Other local runs report a skip.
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

REPO="$SANDBOX_ROOT/repo"
mkdir -p "$REPO/src"
reg() { python3 -B "$REG_CLI" --root "$REPO" "$@"; }
reg init >/dev/null 2>&1 || { printf 'reg init failed\n'; exit 1; }

cat > "$REPO/src/app.py" <<'EOF'
def alpha():
    a = 1
    return a


def beta():
    try:
        return int("x")
    except ValueError:
        return 0
EOF
mk() {  # mk <title> <affects> [extra flags...]
    local title="$1" affects="$2"; shift 2
    reg new --kind fallback --title "$title" --disposition accepted --reason r \
        --reopen-when w --affects "$affects" "$@" 2>&1 | sed -n 's/^\([A-Z]*-[0-9]*\) .*/\1/p'
}
FILE_REC="$(mk 'File-wide rule' src/app.py)"
ALPHA="$(mk 'Alpha rule' src/app.py --symbol src/app.py::alpha)"
BETA="$(mk 'Beta rule about parsing' src/app.py --symbol src/app.py::beta)"
expect_pass "the fixture records were written" test -n "$FILE_REC" -a -n "$ALPHA" -a -n "$BETA"

printf 'without the SDK\n'
SHIM="$SANDBOX_ROOT/no-sdk"
mkdir -p "$SHIM/mcp"
printf 'raise ImportError("No module named %s")\n' "'mcp'" > "$SHIM/mcp/__init__.py"
err="$(PYTHONPATH="$SHIM" reg mcp 2>&1 </dev/null)"; rc=$?
expect_eq "reg mcp exits 1 when the SDK cannot be imported" "1" "$rc"
expect_pass "...and names the extra to install, under the distribution's name" \
    grep -qF "'chestertons-fence[mcp]==" <<<"$err"
version="$(python3 -B "$REG_CLI" --version | awk '{print $2}')"
expect_pass "...pinned to this release" grep -qF "==$version'" <<<"$err"
expect_pass "every other command still runs without it" \
    bash -c "PYTHONPATH='$SHIM' python3 -B '$REG_CLI' --root '$REPO' query --file src/app.py --ids | grep -q '$ALPHA'"

if ! python3 -c 'import mcp.client.stdio' 2>/dev/null; then  # @reg 0527
    if [[ "${REG_REQUIRE_MCP-}" == 1 ]]; then
        printf 'The MCP SDK is required for verification. Install mcp>=2.3,<3 for python3.\n' >&2
        exit 2
    elif [[ -n "${CI-}" ]]; then
        expect_pass "CI has the MCP SDK installed for python3" false
    else
        printf 'SKIP the MCP SDK is not importable by python3 (%s); install mcp>=2.3,<3 to run the rest\n' \
            "$(command -v python3)"
    fi
    test_summary
    exit $?
fi

printf 'through the SDK client\n'
# The tools are what an agent calls unprompted, so none may run code the
# checkout supplies (TODO-0587): with `reg verify` enabled, a record's check
# and a declared tool each leave a marker if anything runs them.
CHECK_RAN="$SANDBOX_ROOT/check-ran" TOOL_RAN="$SANDBOX_ROOT/tool-ran"
printf 'verify: enabled\n' >> "$REPO/.reg/config"
mkdir -p "$REPO/bin"
cat > "$REPO/bin/marktool" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> '$TOOL_RAN'
case "\$1" in --version) echo 'marktool 3.1.0' ;; *) echo 'Usage: marktool [--input FILE]' ;; esac
EOF
chmod +x "$REPO/bin/marktool"
export PATH="$REPO/bin:$PATH"
reg tool add marktool >/dev/null 2>&1
reg tool capture marktool >/dev/null 2>&1
printf '#!/usr/bin/env bash\nmarktool --inptu x\n' > "$REPO/src/run.sh"
CHECKED="$(reg new --kind decision --title 'run.sh calls marktool' --disposition accepted --reason r \
    --reopen-when w --affects src/run.sh --check "touch '$CHECK_RAN'" 2>&1 \
    | sed -n 's/^\([A-Z]*-[0-9]*\) .*/\1/p')"
expect_pass "the capture and the checked record exist" \
    test -d "$REPO/docs/help/marktool/3.1.0" -a -n "$CHECKED"
reg verify "$CHECKED" >/dev/null 2>&1
expect_pass "the markers work: reg verify runs the check" test -e "$CHECK_RAN"
expect_pass "...and capture ran the tool" test -s "$TOOL_RAN"
rm -f "$CHECK_RAN" "$TOOL_RAN"
cat > "$SANDBOX_ROOT/calls.json" <<EOF
[["records_for_file", {"path": "src/app.py"}],
 ["records_for_file", {"path": "src/app.py", "start_line": 2}],
 ["records_for_file", {"path": "src/app.py", "end_line": 2}],
 ["records_for_file", {"path": "src/app.py", "start_line": 5, "end_line": 2}],
 ["records_for_file", {"path": "src", "start_line": 2}],
 ["show_record", {"id": "$BETA"}],
 ["show_record", {"id": "9999"}],
 ["search_records", {"text": "parsing"}],
 ["search_records", {"kind": ["fallback"], "limit": 1}],
 ["suggest_records", {}],
 ["records_for_file", {"path": "src/run.sh"}],
 ["show_record", {"id": "$CHECKED"}],
 ["search_records", {"text": "marktool"}],
 ["suggest_records", {"paths": ["src/run.sh"]}]]
EOF
before="$(cd "$REPO" && find . -type f -newer "$SANDBOX_ROOT/calls.json" | sort)"
# Started from another directory: a relative path in a call is the repository's.
out="$(cd "$SANDBOX_ROOT" && python3 -B "$TEST_DIR/_mcp_client.py" "$SANDBOX_ROOT/calls.json" \
    -- python3 -B "$REG_CLI" --root "$REPO" mcp 2>"$SANDBOX_ROOT/mcp.err")"
expect_pass "the client session completed" jq -e '.calls | length == 14' <<<"$out"
call() { jq -c ".calls[$1].value" <<<"$out"; }
failed() { jq -e ".calls[$1].error" <<<"$out" >/dev/null; }

expect_eq "the server is named chesterton" '"chesterton"' "$(jq -c .server <<<"$out")"
expect_eq "...and reports this release" "\"$version\"" "$(jq -c .version <<<"$out")"
expect_pass "...and tells the agent when to call it" \
    jq -e '.instructions | test("Before changing a file, call records_for_file")' <<<"$out"
expect_eq "four tools, each marked read-only" \
    '{"records_for_file":true,"search_records":true,"show_record":true,"suggest_records":true}' \
    "$(jq -cS .tools <<<"$out")"

expect_eq "records_for_file answers what reg query --file --json prints" \
    "$(reg query --file src/app.py --json | jq -cS .)" "$(call 0 | jq -cS .records)"
narrowed="$(call 1)"
expect_pass "a line inside alpha keeps alpha's record" jq -e --arg i "$ALPHA" '[.records[].id] | index($i)' <<<"$narrowed"
expect_pass "...and the record naming no symbol" jq -e --arg i "$FILE_REC" '[.records[].id] | index($i)' <<<"$narrowed"
expect_fail "...but not beta's" jq -e --arg i "$BETA" '[.records[].id] | index($i)' <<<"$narrowed"
expect_pass "...which is NAMED under elsewhere, never dropped" \
    jq -e --arg i "$BETA" '[.elsewhere[].id] | index($i)' <<<"$narrowed"
expect_eq "...and the range is echoed" "[2,2]" "$(jq -c .lines <<<"$narrowed")"
expect_pass "end_line without start_line is refused" failed 2
expect_pass "a backwards range is refused" failed 3
expect_pass "a range over a directory is refused" failed 4

expect_eq "show_record answers what reg show --json prints" \
    "$(reg show "$BETA" --json | jq -cS .)" "$(call 5 | jq -cS .records)"
expect_pass "an unknown id is a tool error" failed 6
expect_pass "...carrying reg's own message" jq -e '.calls[6].value | test("no record matching")' <<<"$out"

expect_eq "search_records answers what reg query --grep --json prints" \
    "$(reg query --grep parsing --json --limit 50 | jq -cS .)" "$(call 7 | jq -cS .records)"
expect_pass "...and says when --limit withheld some" \
    jq -e '.notes | any(test("showing 1 of"))' <<<"$(call 8)"

expect_eq "suggest_records answers what reg suggest --json prints" \
    "$(reg suggest --json | jq -cS .)" "$(call 9 | jq -cS 'del(.notes)')"
expect_pass "...and drafts the unrecorded except in beta" \
    jq -e '.drafts | any(.symbol == "beta")' <<<"$(call 9)"

after="$(cd "$REPO" && find . -type f -newer "$SANDBOX_ROOT/calls.json" | sort)"
expect_eq "the session wrote nothing in the repository" "$before" "$after"
expect_pass "the calls about run.sh answered" \
    bash -c 'jq -e --arg i "$1" "[.calls[10].value.records[].id] | index(\$i)" <<<"$2" >/dev/null &&
             jq -e ".calls[12].error | not" <<<"$2" >/dev/null' _ "$CHECKED" "$out"
expect_fail "no tool ran the record's check, even with verify enabled" test -e "$CHECK_RAN"
expect_fail "...nor the declared tool" test -e "$TOOL_RAN"

# The client changes the fixture between requests. The same server must
# produce the same drafts as a fresh CLI for each configuration (TODO-0589).
expect_pass "MCP forgets removed and replaced language mappings" \
    python3 -B - "$REPO" "$REG_CLI" <<'PY'
import json, subprocess, sys
from pathlib import Path
import anyio
from mcp.client.session import ClientSession
from mcp.client.stdio import StdioServerParameters, stdio_client

root = Path(sys.argv[1])
config = root / ".reg/config"
original = config.read_text()
argv = [sys.argv[2], "--root", str(root)]
paths = ["src/ext.zzz", "src/File.zz", "src/runme", "src/comment.py"]
for path in paths:
    (root/path).write_text("#!/usr/bin/python\n# x = value or 0\nx = value or 0\n")
custom = """langset_ext:
  - .zzz=python
langset_file:
  - File.zz=python
langset_shebang:
  - python=shell
langset_comment:
  - python=;;
"""

async def compare():
    params = StdioServerParameters(command=sys.executable, args=[*argv, "mcp"])
    async with stdio_client(params) as streams, ClientSession(*streams) as session:
        await session.initialize()
        snapshots = []
        for overlay in (custom, custom.replace(".zzz=python", ".zzz=shell"), ""):
            config.write_text(original + "\n" + overlay)
            expected = json.loads(subprocess.check_output(
                [sys.executable, *argv, "suggest", "--json", *paths]))
            result = await session.call_tool("suggest_records", {"paths": paths})
            assert not result.is_error, result
            actual = json.loads(result.content[0].text)
            actual.pop("notes")
            assert actual == expected, (actual, expected)
            snapshots.append(expected)
        first, replaced, default = snapshots
        assert first != replaced and first["scanned"] == 4 and default["scanned"] == 2
        assert sum(len(d["sites"]) for d in first["drafts"] if d["path"] == paths[3]) == 2
        assert {d["path"] for d in default["drafts"]} == set(paths[2:])
        assert all(len(d["sites"]) == 1 for d in default["drafts"])

anyio.run(compare)
PY
test_summary
