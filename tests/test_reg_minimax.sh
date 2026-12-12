#!/usr/bin/env bash
# Description: `reg setup minimax` wires reg's hook into MiniMax Code's
# hooks.json (ADR-0567).
#
# MiniMax Code reads a Claude-shaped hooks.json from its data dir
# ($MINIMAX_DATA_DIR, default ~/.minimax), sends Claude's payload fields, runs a
# hook from the session's directory, and passes a PostToolUse or
# UserPromptSubmit additionalContext to the model. So the hook is Claude's
# script, unchanged. What differs is a top-level "enabled": the user's hooks
# run only when it is true, and a missing key means off.
#
# What is pinned, and why each is silent when it breaks:
#   * the wired command answers MiniMax's own tool shapes -- write names its
#     file in `path`, edit in `file_path` -- with the record.
#   * "enabled" is set only where nothing else would start running: on a file
#     reg creates, or one holding only reg's hooks. Turning it on over someone
#     else's hooks would start commands that never ran before; leaving it off
#     silently would make the hook inert. So that case is said, by setup and by
#     doctor.
#   * a re-run changes nothing; a hand-written reg command is a conflict.
# When MCODE_BIN names a MiniMax Code that can run, it also runs against the
# scripted model server; otherwise that part says so and is skipped.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
REG="$REPO_ROOT/reg.py"
command -v jq >/dev/null || { printf 'FAIL jq is required for this suite\n'; exit 1; }

SANDBOX_ROOT="$(mktemp -d)"
SERVER_PID=""
cleanup() { [[ -n "$SERVER_PID" ]] && kill "$SERVER_PID" 2>/dev/null; rm -rf "${SANDBOX_ROOT:?}"; return 0; }
trap cleanup EXIT
export XDG_RUNTIME_DIR="$SANDBOX_ROOT/run"; mkdir -m 700 "$XDG_RUNTIME_DIR"
export HOME="$SANDBOX_ROOT/home"; mkdir -p "$HOME"
export PYTHONDONTWRITEBYTECODE=1
unset MINIMAX_DATA_DIR REG_BIN

REPO="$SANDBOX_ROOT/repo"; mkdir -p "$REPO/src"; : > "$REPO/src/loaders.py"
(cd "$REPO" && git init -q . && python3 -B "$REG_CLI" init >/dev/null 2>&1 \
    && python3 -B "$REG_CLI" new --kind fallback --title "Parser returns empty" \
       --affects 'src/*.py' --disposition accepted --reason "r" --reopen-when "w" >/dev/null 2>&1)

DATA="$HOME/.minimax"
HOOKS="$DATA/hooks.json"
msetup() { python3 -B "$REG_CLI" setup minimax "$@"; }
commands_for() { jq -r --arg e "$1" '[.hooks[$e][]? | .hooks[]? | .command] | .[]' "$HOOKS"; }
WANT="env REG_BIN='$REG' bash '$DATA/reg-hook.sh'"
doctor_line() { (cd "$REPO" && python3 -B "$REG_CLI" doctor 2>&1 | grep 'minimax-hook:'); }

printf 'a fresh setup\n'
expect_pass "doctor: not wired is info" grep -q '^\[info\] minimax-hook: ' <<<"$(doctor_line)"
out="$(msetup 2>&1)"; rc=$?
expect_eq "exits 0" "0" "$rc"
expect_pass "the hook script is a link to the shipped one" \
    test "$(readlink "$DATA/reg-hook.sh")" = "$REPO_ROOT/integrations/claude/reg-hook.sh"
expect_eq "PostToolUse runs it, with REG_BIN naming this reg" "$WANT" "$(commands_for PostToolUse)"
expect_eq "... on MiniMax's file-writing tools" "edit|write" "$(jq -r '.hooks.PostToolUse[0].matcher' "$HOOKS")"
expect_eq "UserPromptSubmit runs it too" "$WANT" "$(commands_for UserPromptSubmit)"
expect_eq "a file reg created is switched on" "true" "$(jq -r '.enabled' "$HOOKS")"
expect_pass "no skills are linked under MiniMax's data dir" test ! -e "$DATA/skills"
expect_pass "doctor: wired and on is ok" grep -q '^\[ok  \] minimax-hook: ' <<<"$(doctor_line)"

printf 'the wired command, fed the payloads MiniMax Code sends\n'
hook() {  # <event> <session> <json fragment> -> what the wired command prints, run from the repo
    local cmd; cmd="$(commands_for "$1")"
    jq -nc --arg e "$1" --arg s "$2" --arg cwd "$REPO" --argjson f "$3" \
        '{hook_event_name: $e, session_id: $s, transcript_path: null, cwd: $cwd} + $f' \
        | (cd "$REPO" && sh -c "$cmd" 2>/dev/null)
}
ctx() { jq -r '.hookSpecificOutput.additionalContext // empty' <<<"$1"; }
out="$(hook PostToolUse m1 "$(jq -nc --arg p "$REPO/src/loaders.py" '{tool_name: "write", tool_input: {path: $p, content: "x"}}')")"
expect_pass "write (its file in path) gets the record" grep -q 'Parser returns empty' <<<"$(ctx "$out")"
out="$(hook PostToolUse m2 "$(jq -nc --arg p "$REPO/src/loaders.py" '{tool_name: "edit", tool_input: {file_path: $p, old_string: "a", new_string: "b"}}')")"
expect_pass "edit (its file in file_path) gets the record" grep -q 'Parser returns empty' <<<"$(ctx "$out")"
out="$(hook UserPromptSubmit m3 '{"prompt": "please tidy src/loaders.py"}')"
expect_pass "a prompt naming the file gets it" grep -q 'Parser returns empty' <<<"$(ctx "$out")"

printf 'a re-run, and the edges\n'
cp "$HOOKS" "$SANDBOX_ROOT/hooks.before"
out="$(msetup 2>&1)"; rc=$?
expect_eq "a re-run exits 0" "0" "$rc"
expect_pass "... and leaves hooks.json byte-identical" cmp -s "$HOOKS" "$SANDBOX_ROOT/hooks.before"
HAND="env REG_BIN='/opt/other/reg' bash '$DATA/reg-hook.sh'"
jq --arg c "$HAND" '.hooks.UserPromptSubmit[0].hooks[0].command = $c' "$HOOKS" > "$HOOKS.tmp" && mv "$HOOKS.tmp" "$HOOKS"
out="$(msetup 2>&1)"; rc=$?
expect_eq "a hand-written reg hook command is a conflict (exit 1)" "1" "$rc"
expect_pass "doctor warns that it names a reg that is not there" \
    grep -q 'minimax-hook: .*not there' <<<"$(doctor_line)"
msetup --force >/dev/null 2>&1
expect_eq "--force rewrites it in place" "$WANT" "$(commands_for UserPromptSubmit)"
jq '.enabled = false' "$HOOKS" > "$HOOKS.tmp" && mv "$HOOKS.tmp" "$HOOKS"
out="$(msetup 2>&1)"
expect_eq "\"enabled\": false is the person's choice and stays" "false" "$(jq -r '.enabled' "$HOOKS")"
expect_pass "... and setup says the hooks do not run" grep -q 'MiniMax Code runs none of them' <<<"$out"
expect_pass "... and so does doctor" grep -q 'minimax-hook: .*switched off' <<<"$(doctor_line)"

printf 'beside hooks that never ran\n'
OTHER="$SANDBOX_ROOT/other"; mkdir -p "$OTHER"
printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"notify-send done"}]}]}}\n' > "$OTHER/hooks.json"
out="$(msetup --config-dir "$OTHER" 2>&1)"; rc=$?
expect_eq "exits 0" "0" "$rc"
expect_eq "it does not switch on hooks that have never run" "null" "$(jq -r '.enabled' "$OTHER/hooks.json")"
expect_eq "... which stay as they were" "notify-send done" "$(jq -r '.hooks.Stop[0].hooks[0].command' "$OTHER/hooks.json")"
expect_pass "... and says how to switch them on" grep -q '"enabled": true' <<<"$out"
out="$(MINIMAX_DATA_DIR="$SANDBOX_ROOT/viaenv" msetup 2>&1)"
expect_pass "MINIMAX_DATA_DIR moves the data dir" test -L "$SANDBOX_ROOT/viaenv/reg-hook.sh"
out="$(msetup --config-dir "$SANDBOX_ROOT/mdry" --dry-run 2>&1)"; rc=$?
expect_eq "--dry-run exits 0" "0" "$rc"
expect_pass "--dry-run writes nothing" test ! -e "$SANDBOX_ROOT/mdry"

# MiniMax Code itself, against the scripted model server, when one can run.
if [[ -n "${MCODE_BIN:-}" ]]; then
    printf 'MiniMax Code, a scripted model\n'
    msetup --force >/dev/null 2>&1
    jq '.enabled = true' "$HOOKS" > "$HOOKS.tmp" && mv "$HOOKS.tmp" "$HOOKS"
    cat > "$SANDBOX_ROOT/script.json" <<'JSON'
[{"content": null, "tool_calls": [{"name": "write", "arguments": {"path": "src/loaders.py", "content": "x = 1\n"}}]},
 {"content": "Done."}]
JSON
    python3 -B "$TEST_DIR/_fake_openai.py" "$SANDBOX_ROOT/script.json" "$SANDBOX_ROOT/port" \
        "$SANDBOX_ROOT/requests.jsonl" & SERVER_PID=$!
    for _ in $(seq 50); do [[ -s "$SANDBOX_ROOT/port" ]] && break; sleep 0.1; done
    FAKE_KEY=x "$MCODE_BIN" provider add --name fake --base-url "http://127.0.0.1:$(cat "$SANDBOX_ROOT/port")/v1" \
        --api-format openai-completions --model scripted --api-key-env FAKE_KEY >/dev/null 2>&1
    model="$("$MCODE_BIN" provider list 2>/dev/null | grep -o '[^ ]*fake[^ ]*/scripted' | head -1)"
    (cd "$REPO" && FAKE_KEY=x timeout 120 "$MCODE_BIN" exec --cwd "$REPO" --permission full \
        --model "${model:-fake/scripted}" "Please tidy src/loaders.py" </dev/null >"$SANDBOX_ROOT/mcode.out" 2>&1)
    expect_pass "the first request carried the prompt's record" \
        grep -q 'Parser returns empty' <<<"$(sed -n 1p "$SANDBOX_ROOT/requests.jsonl" 2>/dev/null)"
    expect_pass "the second carried the records after the write" \
        grep -q 'Registry records governing src/loaders.py' <<<"$(sed -n 2p "$SANDBOX_ROOT/requests.jsonl" 2>/dev/null)"
else
    printf 'skip: MCODE_BIN is not set; MiniMax Code itself is not run\n'
fi

test_summary
