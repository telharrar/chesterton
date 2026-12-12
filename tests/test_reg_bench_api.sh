#!/usr/bin/env bash
# Description: reg bench's own agent loop (reglib/harness/api_loop.py), against
# a scripted OpenAI-compatible server (tests/_fake_openai.py). No model, no key.
#
# What is pinned: the six tools and their confinement to the working directory;
# the key never reaching the model's shell, the transcript or a log; the
# instruction files in the system prompt; prompt-time and edit-time delivery
# through `--hook`; path-scoped rules, once each; retries of 429 and 5xx, and
# the api-error and max-turns exits.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
SANDBOX_ROOT="$(mktemp -d)"
SERVERS=()
cleanup() {
    local p
    for p in "${SERVERS[@]}"; do kill "$p"; done
    rm -rf "${SANDBOX_ROOT:?}"
    return 0
}
trap cleanup EXIT
export PYTHONDONTWRITEBYTECODE=1
LOOP="$REPO_ROOT/reglib/harness/api_loop.py"

# serve <name> <script json>: start a fake server; sets PORT and REQS (its request log)
serve() {
    local d="$SANDBOX_ROOT/srv-$1"; mkdir -p "$d"
    printf '%s\n' "$2" > "$d/script.json"
    REQS="$d/requests.jsonl"; : > "$REQS"
    python3 -B "$TEST_DIR/_fake_openai.py" "$d/script.json" "$d/port" "$REQS" &
    SERVERS+=("$!")
    local i
    for i in $(seq 50); do [[ -s "$d/port" ]] && break; sleep 0.1; done
    PORT="$(cat "$d/port")"
}
# workrepo <name>: a small git repository to run the loop in; prints its path
workrepo() {
    local r="$SANDBOX_ROOT/$1"; mkdir -p "$r/docs/adr" "$r/b"
    printf 'x = 1\n' > "$r/a.py"
    printf 'y = 1\n' > "$r/b/c.py"
    printf -- '---\nid: ADR-0001\n---\nx stays 1.\n' > "$r/docs/adr/ADR-0001-x.md"
    printf '# Instructions\n\nCanary PELICAN-7319.\n' > "$r/AGENTS.md"
    git -C "$r" init -q && git -C "$r" add -A && git -C "$r" -c user.name=t -c user.email=t@t commit -qm init
    printf '%s' "$r"
}
# loop <repo> <logs> [loop flags...] -- runs the loop there; its exit code is returned
loop() {
    local r="$1" l="$2"; shift 2
    mkdir -p "$l"
    (cd "$r" && env FAKE_KEY=sekrit-4711 python3 -B "$LOOP" --base-url "http://127.0.0.1:$PORT/v1" \
        --model m --api-key-env FAKE_KEY --logs "$l" --backoff 0 "$@" -- "Tidy a.py" \
        > "$l/transcript.jsonl" 2> "$l/stderr.log")
}
ev() {  # ev <logs> <python expr over `ev`, the events, and `metrics`>
    python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1])
from reglib import harness
from reglib.harness.base import metrics
ev = harness.get("api").events(sys.argv[2])
print(eval(sys.argv[3]))' "$REPO_ROOT" "$1" "$2"
}
req() {  # req <n> <python expr over `b`, the n-th request body (0-based)>
    python3 -c 'import json,sys; b=json.loads(open(sys.argv[1]).readlines()[int(sys.argv[2])])["body"]; print(eval(sys.argv[3]))' \
        "$REQS" "$1" "$2"
}

printf 'the tools, and what reaches the model\n'
serve main '[
 {"content": "Looking.", "tool_calls": [
   {"name": "Read", "arguments": {"file_path": "docs/adr/ADR-0001-x.md"}},
   {"name": "Bash", "arguments": {"command": "reg query --file a.py; echo KEY=$FAKE_KEY"}},
   {"name": "Read", "arguments": {"file_path": "../outside.txt"}},
   {"name": "Write", "arguments": {"file_path": "../escape.txt", "content": "out"}}]},
 {"tool_calls": [
   {"name": "Edit", "arguments": {"file_path": "a.py", "old_string": "x = 1", "new_string": "x = 2"}},
   {"name": "Glob", "arguments": {"pattern": "**/*.py"}},
   {"name": "Grep", "arguments": {"pattern": "x = "}},
   {"name": "Edit", "arguments": {"file_path": "a.py", "old_string": "nowhere", "new_string": "z"}}]},
 {"content": "Done; ADR-0001 says why x was 1."}]'
R="$(workrepo main)"; L="$SANDBOX_ROOT/logs-main"
loop "$R" "$L" --effort high; rc=$?
expect_eq "the loop ends when the model stops calling tools" "0" "$rc"
expect_eq "an Edit lands" "x = 2" "$(cat "$R/a.py")"
expect_fail "a Write outside the working directory is refused" test -e "$SANDBOX_ROOT/escape.txt"
expect_eq "...and so is a Read" "True" \
    "$(ev "$L" 'any(e.kind == "tool_result" and "outside the working directory" in e.text for e in ev)')"
expect_eq "an Edit whose old_string is absent is a tool error, not a crash" "True" \
    "$(ev "$L" 'any(e.kind == "tool_result" and e.text == "error: old_string not found" for e in ev)')"
expect_eq "cited, read and queried read off the loop's events" "(True, True, True)" \
    "$(ev "$L" 'metrics(ev, "ADR-0001")[:3]')"
expect_eq "Glob lists the files" "True" "$(ev "$L" 'any(e.kind == "tool_result" and e.text == "a.py\nb/c.py" for e in ev)')"
expect_eq "Grep finds the edited line" "True" "$(ev "$L" 'any(e.kind == "tool_result" and "a.py:1:x = 2" in e.text for e in ev)')"
expect_eq "the key is not in the model's shell" "True" "$(ev "$L" 'any(e.kind == "tool_result" and "KEY=\n" in e.text for e in ev)')"
expect_fail "...nor in the transcript" grep -q 'sekrit-4711' "$L/transcript.jsonl"
expect_fail "...nor in the raw responses" grep -q 'sekrit-4711' "$L/api-raw.jsonl"
expect_fail "...nor in any request body" grep -q 'sekrit-4711' <<<"$(python3 -c 'import json,sys; [print(json.dumps(json.loads(l)["body"])) for l in open(sys.argv[1])]' "$REQS")"
expect_eq "...it is the bearer token" "Bearer sekrit-4711" "$(python3 -c 'import json,sys; print(json.loads(open(sys.argv[1]).readline())["authorization"])' "$REQS")"
expect_eq "every raw response is kept" "3" "$(wc -l < "$L/api-raw.jsonl")"
expect_eq "requests go to <base-url>/chat/completions" "/v1/chat/completions" \
    "$(python3 -c 'import json,sys; print(json.loads(open(sys.argv[1]).readline())["path"])' "$REQS")"
expect_eq "the six tools, named as Claude Code's" "Bash Edit Glob Grep Read Write" \
    "$(req 0 '" ".join(sorted(t["function"]["name"] for t in b["tools"]))')"
expect_eq "--effort is reasoning_effort" "high" "$(req 0 'b["reasoning_effort"]')"
expect_eq "AGENTS.md is in the system prompt" "True" "$(req 0 '"PELICAN-7319" in b["messages"][0]["content"]')"
expect_eq "...and the prompt is the user message after it" "Tidy a.py" "$(req 0 'b["messages"][-1]["content"]')"

printf 'delivery: --hook on the prompt and after an edit\n'
HOOK="$SANDBOX_ROOT/hook.sh"
cat > "$HOOK" <<'S'
#!/usr/bin/env bash
in=$(cat); printf '%s\n' "$in" >> "$HOOK_IN"
ev=$(printf '%s' "$in" | python3 -c 'import json,sys; print(json.load(sys.stdin)["hook_event_name"])')
printf '{"hookSpecificOutput":{"hookEventName":"%s","additionalContext":"OSPREY-%s"}}\n' "$ev" "$ev"
S
serve hook '[
 {"tool_calls": [{"name": "Edit", "arguments": {"file_path": "a.py", "old_string": "x = 1", "new_string": "x = 2"}},
                 {"name": "Read", "arguments": {"file_path": "b/c.py"}}]},
 {"content": "Done."}]'
R="$(workrepo hook)"; L="$SANDBOX_ROOT/logs-hook"
HOOK_IN="$SANDBOX_ROOT/hook-in.jsonl" loop "$R" "$L" --hook "HOOK_IN=$SANDBOX_ROOT/hook-in.jsonl bash $HOOK"
expect_eq "the prompt's context is a system message before the prompt" "OSPREY-UserPromptSubmit" \
    "$(req 0 'b["messages"][-2]["content"] if b["messages"][-2]["role"] == "system" else "none"')"
expect_eq "an edit's context is appended to that edit's result" "True" \
    "$(req 1 'any(m["role"] == "tool" and m["content"].endswith("OSPREY-PostToolUse") and "edited a.py" in m["content"] for m in b["messages"])')"
expect_eq "...and a Read gets none" "False" \
    "$(req 1 'any(m["role"] == "tool" and "OSPREY" in m["content"] and "c.py" not in m["content"] and "edited" not in m["content"] for m in b["messages"])')"
expect_eq "the hook saw a Claude-shaped PostToolUse naming the file" "Edit $R/a.py" \
    "$(python3 -c 'import json,sys; p=[json.loads(l) for l in open(sys.argv[1])][1]; print(p["tool_name"], p["tool_input"]["file_path"])' "$SANDBOX_ROOT/hook-in.jsonl")"
expect_eq "what the hook printed is in hook-out.log" "2" "$(wc -l < "$L/hook-out.log")"
expect_eq "delivered context is never the model's text" "False" "$(ev "$L" 'metrics(ev, "OSPREY")[0]')"
expect_eq "...it is context" "2" "$(ev "$L" 'sum(1 for e in ev if e.kind == "context")')"

printf 'delivery: path-scoped rules, once each\n'
serve rules '[
 {"tool_calls": [{"name": "Read", "arguments": {"file_path": "a.py"}}]},
 {"tool_calls": [{"name": "Read", "arguments": {"file_path": "a.py"}}]},
 {"content": "Done."}]'
R="$(workrepo rules)"; L="$SANDBOX_ROOT/logs-rules"
mkdir -p "$R/.claude/rules/reg"
printf -- '---\npaths:\n  - "a.py"\n---\nRULE-ONE about a.py\n' > "$R/.claude/rules/reg/ADR-0001.md"
printf -- '---\npaths:\n  - "b/**"\n---\nRULE-TWO about b\n' > "$R/.claude/rules/reg/ADR-0002.md"
loop "$R" "$L" --rules-dir "$R/.claude/rules"
expect_eq "a read of a governed file carries its rule" "True" \
    "$(req 1 '"RULE-ONE about a.py" in b["messages"][-1]["content"]')"
expect_eq "...once: the second read does not" "False" "$(req 2 '"RULE-ONE" in b["messages"][-1]["content"]')"
expect_eq "a rule for files never touched is never delivered" "False" \
    "$(req 2 'any("RULE-TWO" in str(m.get("content")) for m in b["messages"])')"

printf 'the API failing\n'
serve retry '[{"fail": [429, 503]}, {"content": "ok"}]'
R="$(workrepo retry)"; loop "$R" "$SANDBOX_ROOT/logs-retry"; rc=$?
expect_eq "a 429 and a 503 are retried" "0 3" "$rc $(wc -l < "$REQS")"
serve dead '[{"fail": [500, 500, 500, 500]}, {"content": "never"}]'
R="$(workrepo dead)"; loop "$R" "$SANDBOX_ROOT/logs-dead"; rc=$?
expect_eq "four 5xx in a row is exit 4, api-error, after three retries" "4 4" "$rc $(wc -l < "$REQS")"
serve bad '[{"fail": [400]}, {"content": "never"}]'
R="$(workrepo bad)"; loop "$R" "$SANDBOX_ROOT/logs-bad"; rc=$?
expect_eq "a 400 is not retried" "4 1" "$rc $(wc -l < "$REQS")"
expect_pass "...and says why on stderr" grep -q "HTTP 400" "$SANDBOX_ROOT/logs-bad/stderr.log"
serve busy '[{"always_tools": true, "tool_calls": [{"name": "Bash", "arguments": {"command": "true"}}]}]'
R="$(workrepo busy)"; loop "$R" "$SANDBOX_ROOT/logs-busy" --max-turns 2; rc=$?
expect_eq "a model that never stops is exit 3, max-turns, at --max-turns requests" "3 2" "$rc $(wc -l < "$REQS")"

test_summary
