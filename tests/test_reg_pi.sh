#!/usr/bin/env bash
# Description: reg's records in pi (the pi coding agent): the `chesterton`
# extension reg ships (integrations/pi/chesterton) and `reg setup pi`, which
# links it (ADR-0566).
#
# The extension answers two pi events with `reg hook`: `before_agent_start`
# adds the records for the files a prompt names as a message, and `tool_result`
# appends the records for the file an `edit` or `write` changed to that tool's
# result, which is what the model reads next.
#
# Three parts. The extension's handlers run under Node with a stand-in `pi`
# (Node strips the TypeScript types itself). Setup and doctor run as usual.
# Then, when a pi is at hand (PI_BIN, or `pi` on PATH), the real pi runs a
# scripted model (tests/_fake_openai.py, streaming) and the requests it sends
# are read for the records: the proof that pi loads the linked extension and
# the model is shown what it returns. Without node or pi, those parts say so
# and are skipped.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
REG="$REPO_ROOT/reg.py"
EXT="$REPO_ROOT/integrations/pi/chesterton"

SANDBOX_ROOT="$(mktemp -d)"
SERVER_PID=""
cleanup() { [[ -n "$SERVER_PID" ]] && kill "$SERVER_PID" 2>/dev/null; rm -rf "${SANDBOX_ROOT:?}"; return 0; }
trap cleanup EXIT
export XDG_RUNTIME_DIR="$SANDBOX_ROOT/run"; mkdir -m 700 "$XDG_RUNTIME_DIR"
PI_BIN="${PI_BIN:-$(command -v pi || true)}"
export HOME="$SANDBOX_ROOT/home"; mkdir -p "$HOME"
export PI_CODING_AGENT_DIR="$SANDBOX_ROOT/agent"
export PYTHONDONTWRITEBYTECODE=1
unset REG_BIN

REPO="$SANDBOX_ROOT/repo"; mkdir -p "$REPO/src"; : > "$REPO/src/loaders.py"; : > "$REPO/README.md"
(cd "$REPO" && git init -q . && python3 -B "$REG_CLI" init >/dev/null 2>&1 \
    && python3 -B "$REG_CLI" new --kind fallback --title "Parser returns empty" \
       --affects 'src/*.py' --disposition accepted --reason "r" --reopen-when "w" >/dev/null 2>&1)
ELSEWHERE="$SANDBOX_ROOT/elsewhere"; mkdir -p "$ELSEWHERE"

# The handlers, under Node with a stand-in pi. call <ext dir> <event> <event json> <cwd> [session]
HARNESS="$SANDBOX_ROOT/harness.mjs"
cat > "$HARNESS" <<'JS'
import { pathToFileURL } from "node:url";
const [dir, name, event, cwd, session] = process.argv.slice(2);
const mod = await import(pathToFileURL(`${dir}/index.ts`).href);
const handlers = {};
mod.default({ on: (n, fn) => { handlers[n] = fn; } });
const ctx = { cwd, sessionManager: { getSessionId: () => session || "s" } };
const out = await handlers[name](JSON.parse(event), ctx);
process.stdout.write(JSON.stringify(out ?? null));
JS
NODE_OK=0
if command -v node >/dev/null && node --experimental-strip-types -e '' >/dev/null 2>&1; then NODE_OK=1; fi
call() { (cd "$ELSEWHERE" && node --experimental-strip-types --no-warnings "$HARNESS" "$@" 2>/dev/null); }
edit() {  # <session> <tool> <path> [isError]
    call "$EXT" tool_result "$(jq -nc --arg t "$2" --arg p "$3" --argjson e "${4:-false}" \
        '{toolName: $t, toolCallId: "c1", input: {path: $p}, content: [{type: "text", text: "Edited."}],
          details: {}, isError: $e}')" "$REPO" "$1"
}
last_text() { jq -r '.content[-1].text // empty' <<<"$1"; }

if (( NODE_OK )); then
    printf 'a prompt naming a governed file\n'
    out="$(call "$EXT" before_agent_start '{"messageType": "user", "prompt": "tidy src/loaders.py"}' "$REPO" p1)"
    expect_pass "before_agent_start returns the record as a message" \
        grep -q 'Parser returns empty' <<<"$(jq -r '.message.content // empty' <<<"$out")"
    expect_eq "... of its own type, kept out of the terminal" "chesterton false" \
        "$(jq -r '"\(.message.customType) \(.message.display)"' <<<"$out")"
    expect_eq "a run a custom message started is left alone" "null" \
        "$(call "$EXT" before_agent_start '{"messageType": "custom", "message": {}}' "$REPO" p2)"
    expect_eq "a prompt naming nothing returns nothing" "null" \
        "$(call "$EXT" before_agent_start '{"messageType": "user", "prompt": "hello"}' "$REPO" p3)"

    printf 'an edit\n'
    out="$(edit e1 edit src/loaders.py)"
    expect_pass "edit's result gains the record, the path read against the session's cwd" \
        grep -q 'Parser returns empty' <<<"$(last_text "$out")"
    expect_eq "... after the tool's own text" "Edited." "$(jq -r '.content[0].text' <<<"$out")"
    expect_pass "write's does too, by absolute path" \
        grep -q 'Parser returns empty' <<<"$(last_text "$(edit e2 write "$REPO/src/loaders.py")")"
    expect_eq "a read is left alone" "null" "$(edit e3 read src/loaders.py)"
    expect_eq "a failed edit is left alone" "null" "$(edit e4 edit src/loaders.py true)"
    expect_eq "an ungoverned file is left alone" "null" "$(edit e5 edit README.md)"
    expect_eq "a file in no repository is left alone" "null" "$(edit e6 write "$ELSEWHERE/x.py")"

    printf 'finding reg\n'
    LONE="$SANDBOX_ROOT/lone/chesterton"; mkdir -p "$LONE"; cp "$EXT"/* "$LONE"/
    lone() {  # <session>
        call "$LONE" before_agent_start '{"messageType": "user", "prompt": "tidy src/loaders.py"}' "$REPO" "$1"
    }
    expect_pass "REG_BIN names the reg to run" grep -q 'Parser returns empty' <<<"$(REG_BIN="$REG" lone f1)"
    out="$(REG_BIN="$SANDBOX_ROOT/no-such-reg" PATH="$(dirname "$(command -v node)"):/usr/bin:/bin" lone f2)"
    expect_pass "with no reg to run, it says reg was not consulted" grep -q 'NOT consulted' <<<"$out"
    LINKED="$SANDBOX_ROOT/linked"; mkdir -p "$LINKED"; ln -s "$EXT" "$LINKED/chesterton"
    out="$(call "$LINKED/chesterton" before_agent_start '{"messageType": "user", "prompt": "tidy src/loaders.py"}' "$REPO" f3)"
    expect_pass "linked, it runs the reg of the install it links into" grep -q 'Parser returns empty' <<<"$out"
else
    printf 'skip: node with --experimental-strip-types is not available; the handlers are not run\n'
fi

# `reg setup pi`: the extension linked under pi's agent dir.
setup() { python3 -B "$REG_CLI" setup pi "$@"; }
DEST="$PI_CODING_AGENT_DIR/extensions/chesterton"
doctor_line() { (cd "$REPO" && python3 -B "$REG_CLI" doctor 2>&1 | grep 'pi-extension:'); }

printf 'reg setup pi\n'
expect_pass "doctor: not linked is info" grep -q '^\[info\] pi-extension: ' <<<"$(doctor_line)"
out="$(setup 2>&1)"; rc=$?
expect_eq "exits 0" "0" "$rc"
expect_pass "the extension is a link to the shipped one" test "$(readlink "$DEST")" = "$EXT"
expect_pass "it names ~/.agents/skills for the skills" grep -q 'reg setup skills ~/.agents/skills' <<<"$out"
expect_pass "doctor: linked is ok" grep -q '^\[ok  \] pi-extension: ' <<<"$(doctor_line)"
out="$(setup 2>&1)"
expect_pass "a re-run changes nothing" grep -q 'everything unchanged' <<<"$out"
out="$(setup --config-dir "$SANDBOX_ROOT/agent2" 2>&1)"
expect_pass "--config-dir wins over PI_CODING_AGENT_DIR" test -L "$SANDBOX_ROOT/agent2/extensions/chesterton"
out="$(setup --config-dir "$SANDBOX_ROOT/agentdry" --dry-run 2>&1)"; rc=$?
expect_eq "--dry-run exits 0" "0" "$rc"
expect_pass "--dry-run writes nothing" test ! -e "$SANDBOX_ROOT/agentdry"

# The real pi, against a scripted model. Step 1 edits src/loaders.py; step 2
# stops. The second request carries the edit's result, and the first the
# prompt's message: both are read for the record.
if [[ -n "$PI_BIN" ]] && (( NODE_OK )); then
    printf 'the real pi, a scripted model\n'
    cat > "$SANDBOX_ROOT/script.json" <<JSON
[{"content": null, "tool_calls": [{"name": "write", "arguments": {"path": "src/loaders.py", "content": "x = 1\\n"}}]},
 {"content": "Done."}]
JSON
    python3 -B "$TEST_DIR/_fake_openai.py" "$SANDBOX_ROOT/script.json" "$SANDBOX_ROOT/port" \
        "$SANDBOX_ROOT/requests.jsonl" & SERVER_PID=$!
    for _ in $(seq 50); do [[ -s "$SANDBOX_ROOT/port" ]] && break; sleep 0.1; done
    jq -n --arg url "http://127.0.0.1:$(cat "$SANDBOX_ROOT/port")/v1" \
        '{providers: {fake: {baseUrl: $url, api: "openai-completions", apiKey: "x",
          models: [{id: "scripted", contextWindow: 100000, maxTokens: 1000}]}}}' \
        > "$PI_CODING_AGENT_DIR/models.json"
    (cd "$REPO" && timeout 120 "$PI_BIN" --print --no-session --provider fake --model scripted \
        "Please tidy src/loaders.py" </dev/null >"$SANDBOX_ROOT/pi.out" 2>"$SANDBOX_ROOT/pi.err")
    expect_eq "pi made two model requests" "2" "$(wc -l < "$SANDBOX_ROOT/requests.jsonl" | tr -d ' ')"
    expect_pass "the first carried the prompt's record" \
        grep -q 'Parser returns empty' <<<"$(sed -n 1p "$SANDBOX_ROOT/requests.jsonl")"
    # The prompt already delivered the record whole, so the write's result
    # carries the session's pointer to it: the tool_result handler ran.
    expect_pass "the second carried the records in the write's result" \
        grep -q 'Registry records governing src/loaders.py' <<<"$(sed -n 2p "$SANDBOX_ROOT/requests.jsonl" \
            | jq -r '.body.messages[] | select(.role == "tool") | .content | tostring')"
    expect_eq "and the write happened" "x = 1" "$(cat "$REPO/src/loaders.py")"
else
    printf 'skip: no pi (PI_BIN or pi on PATH); the extension is not run inside pi\n'
fi

test_summary
