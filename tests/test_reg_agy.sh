#!/usr/bin/env bash
# Description: reg's hook in Antigravity CLI (agy): `reg hook` reads agy's
# payloads, and `reg setup agy` wires it into agy's hooks.json (ADR-0564).
#
# agy's PostToolUse cannot add context (its output is `{}` or a replacement of
# the tool's result), so the hook splits in two: PostToolUse queues the edited
# file, and PreInvocation -- before every model call -- delivers what the queue
# and, at a turn's start, the prompt name, as one system message.
#
# What is pinned, and why each is silent when it breaks:
#   * the answer's SHAPE: agy parses hook output strictly, and an unknown key
#     makes the whole output invalid. It fails open and injects nothing, which
#     reads exactly as "no record applies".
#   * the ROOT comes from the payload's cwd: agy runs a hook in the directory
#     holding hooks.json, never in the workspace, so a root found from the
#     process's cwd is no repository at all and the hook says nothing.
#   * a queued file is delivered once, and a read is never queued.
#   * setup leaves every other named hook in hooks.json alone, and a re-run
#     changes nothing.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
REG="$REPO_ROOT/reg.py"
command -v jq >/dev/null || { printf 'FAIL jq is required for this suite\n'; exit 1; }

SANDBOX_ROOT="$(mktemp -d)"
cleanup() { rm -rf "${SANDBOX_ROOT:?}"; return 0; }
trap cleanup EXIT
# The hook's state and queue, and a HOME whose ~/.gemini is the sandbox's.
export XDG_RUNTIME_DIR="$SANDBOX_ROOT/run"; mkdir -m 700 "$XDG_RUNTIME_DIR"
export HOME="$SANDBOX_ROOT/home"; mkdir -p "$HOME"
export PYTHONDONTWRITEBYTECODE=1

REPO="$SANDBOX_ROOT/repo"; mkdir -p "$REPO/src"; : > "$REPO/src/loaders.py"; : > "$REPO/README.md"
(cd "$REPO" && git init -q . && python3 -B "$REG_CLI" init >/dev/null 2>&1 \
    && python3 -B "$REG_CLI" new --kind fallback --title "Parser returns empty" \
       --affects 'src/*.py' --disposition accepted --reason "r" --reopen-when "w" >/dev/null 2>&1)
# Where agy runs a hook from: the directory holding hooks.json, not a repository.
NOWHERE="$SANDBOX_ROOT/nowhere"; mkdir -p "$NOWHERE"

pre() {  # <conversation> <invocationNum> <lastUserInput> -> what reg hook prints
    jq -nc --arg c "$1" --argjson n "$2" --arg u "$3" --arg cwd "$REPO" \
        '{hookEventName: "PreInvocation", conversationId: $c, invocationNum: $n,
          initialNumSteps: 1, lastUserInput: $u, cwd: $cwd, workspacePaths: [$cwd]}' \
        | (cd "$NOWHERE" && python3 -B "$REG_CLI" hook 2>/dev/null)
}
post() {  # <conversation> <tool> <path> -> what reg hook prints
    jq -nc --arg c "$1" --arg t "$2" --arg p "$3" --arg cwd "$REPO" \
        '{hookEventName: "PostToolUse", conversationId: $c, stepIdx: 3, cwd: $cwd,
          workspacePaths: [$cwd], toolCall: {id: "call_1", name: $t, args: {Path: $p}}}' \
        | (cd "$NOWHERE" && python3 -B "$REG_CLI" hook 2>/dev/null)
}
message() { jq -r '.injectSteps[0].systemMessage.systemMessage // empty' <<<"$1"; }
# The one shape agy accepts from a PreInvocation hook: {} or injectSteps alone.
strict() { jq -e '(keys - ["injectSteps"]) == [] and ((.injectSteps // []) | all(keys == ["systemMessage"]))' \
    <<<"$1" >/dev/null 2>&1; }

printf 'a prompt naming a governed file, at the start of a turn\n'
out="$(pre p1 0 'Please tidy src/loaders.py')"
expect_pass "the record is delivered as a system message" grep -q 'Parser returns empty' <<<"$(message "$out")"
expect_pass "in the strict shape agy parses" strict "$out"
expect_eq "a later call in the same turn does not repeat it" "{}" "$(pre p1 1 'Please tidy src/loaders.py')"

printf 'an edit, then the next model call\n'
expect_eq "PostToolUse answers {}" "{}" "$(post e1 edit_file "$REPO/src/loaders.py")"
out="$(pre e1 1 'go on')"
expect_pass "the next PreInvocation delivers the edited file's record" \
    grep -q 'Parser returns empty' <<<"$(message "$out")"
expect_pass "in the strict shape" strict "$out"
expect_eq "once: the call after that has nothing new" "{}" "$(pre e1 2 'go on')"
post w1 write_file "$REPO/src/new.py" >/dev/null
expect_pass "write_file is queued too" grep -q 'Parser returns empty' <<<"$(message "$(pre w1 1 x)")"
post r1 read_file "$REPO/src/loaders.py" >/dev/null
expect_eq "a read is never queued" "{}" "$(pre r1 1 x)"
post o1 edit_file "$SANDBOX_ROOT/elsewhere.py" >/dev/null
expect_eq "a file outside the workspace says nothing" "{}" "$(pre o1 1 x)"
post u1 edit_file "$REPO/README.md" >/dev/null
expect_eq "an ungoverned file says nothing" "{}" "$(pre u1 1 x)"
expect_eq "a prompt that names nothing says nothing" "{}" "$(pre n1 0 'hello there')"
out="$(post s1 edit_file "$REPO/src/loaders.py"; pre s1 0 'now src/loaders.py')"
expect_eq "a queued edit and a prompt naming the same file deliver it once" "1" \
    "$(grep -o 'Parser returns empty' <<<"$out" | wc -l | tr -d ' ')"

printf 'the edges\n'
out="$(jq -nc --arg cwd "$REPO" '{hookEventName: "SessionStart", conversationId: "x1", cwd: $cwd}' \
    | (cd "$NOWHERE" && python3 -B "$REG_CLI" hook 2>/dev/null))"
expect_eq "another event answers {}" "{}" "$out"
out="$(jq -nc '{hookEventName: "PreInvocation", conversationId: "x2", invocationNum: 0,
               lastUserInput: "src/loaders.py", cwd: "/"}' \
    | (cd "$NOWHERE" && python3 -B "$REG_CLI" hook 2>/dev/null))"
expect_eq "a cwd in no repository answers {}" "{}" "$out"
out="$(jq -nc '{hookEventName: "PreInvocation", conversationId: "x3", invocationNum: 0,
               lastUserInput: "src/loaders.py", cwd: "/"}' \
    | (cd "$NOWHERE" && python3 -B "$REG_CLI" --root "$REPO" hook 2>/dev/null))"
expect_pass "an explicit --root wins over the payload's cwd" grep -q 'Parser returns empty' <<<"$out"
cp "$REPO/.reg/config" "$SANDBOX_ROOT/config.good"
printf 'hook_budget: 1\nhook_budget: 2\n' >> "$REPO/.reg/config"
out="$(pre f1 0 'tidy src/loaders.py')"
expect_pass "a failure is said through the system message" grep -q 'reg hook failed' <<<"$(message "$out")"
expect_pass "... in the strict shape" strict "$out"
cp "$SANDBOX_ROOT/config.good" "$REPO/.reg/config"
expect_eq "a Claude payload is still answered in Claude's shape" "PostToolUse" \
    "$(printf '{"hook_event_name":"PostToolUse","session_id":"c1","tool_input":{"file_path":"%s"}}' \
        "$REPO/src/loaders.py" | (cd "$REPO" && python3 -B "$REG_CLI" hook 2>/dev/null) \
        | jq -r '.hookSpecificOutput.hookEventName')"

# `reg setup agy`: the hook script linked under agy's config dir, and a named
# hook "reg" in its hooks.json.
CFG="$HOME/.gemini/config"
HOOKS="$CFG/hooks.json"
asetup() { python3 -B "$REG_CLI" setup agy "$@"; }
WANT="env REG_BIN='$REG' bash '$CFG/reg-hook.sh'"

printf 'reg setup agy, beside a hook already there\n'
mkdir -p "$CFG"
printf '{"other":{"PreInvocation":[{"type":"command","command":"bash notify.sh session"}]}}\n' > "$HOOKS"
out="$(asetup 2>&1)"; rc=$?
expect_eq "exits 0" "0" "$rc"
expect_pass "the hook script is a link to the shipped one" \
    test "$(readlink "$CFG/reg-hook.sh")" = "$REPO_ROOT/integrations/claude/reg-hook.sh"
expect_eq "PreInvocation runs it, flat, with REG_BIN naming this reg" "$WANT" \
    "$(jq -r '.reg.PreInvocation[0].command' "$HOOKS")"
expect_eq "PostToolUse runs it inside a matcher group" "$WANT" \
    "$(jq -r '.reg.PostToolUse[0].hooks[0].command' "$HOOKS")"
expect_eq "... on the file-writing tools" '.*(edit|write|create|replace).*' \
    "$(jq -r '.reg.PostToolUse[0].matcher' "$HOOKS")"
expect_eq "the hook already there survives" "bash notify.sh session" \
    "$(jq -r '.other.PreInvocation[0].command' "$HOOKS")"
expect_pass "no skills are linked under agy's config dir" test ! -e "$CFG/skills"
expect_pass "it names ~/.agents/skills for the skills" grep -q 'reg setup skills ~/.agents/skills' <<<"$out"

printf 'the wired commands, run as agy runs them\n'
run_wired() {  # <event> <payload> -> what the wired command prints, run from the config dir
    local cmd
    if [[ "$1" == PreInvocation ]]; then cmd="$(jq -r '.reg.PreInvocation[0].command' "$HOOKS")"
    else cmd="$(jq -r '.reg.PostToolUse[0].hooks[0].command' "$HOOKS")"; fi
    (cd "$CFG" && sh -c "$cmd" <<<"$2" 2>/dev/null)
}
out="$(run_wired PostToolUse "$(jq -nc --arg cwd "$REPO" --arg p "$REPO/src/loaders.py" \
    '{hookEventName: "PostToolUse", conversationId: "wired1", cwd: $cwd,
      toolCall: {name: "edit_file", args: {Path: $p}}}')")"
expect_eq "PostToolUse answers {}" "{}" "$out"
out="$(run_wired PreInvocation "$(jq -nc --arg cwd "$REPO" \
    '{hookEventName: "PreInvocation", conversationId: "wired1", invocationNum: 1,
      lastUserInput: "x", cwd: $cwd}')")"
expect_pass "PreInvocation delivers the edited file's record" grep -q 'Parser returns empty' <<<"$(message "$out")"
expect_pass "and reg doctor sees the hook wired" \
    bash -c "cd '$REPO' && python3 -B '$REG_CLI' doctor 2>&1 | grep -q 'agy-hook: the agy hook is wired'"

printf 'reg setup agy, re-run\n'
cp "$HOOKS" "$SANDBOX_ROOT/hooks.before"
out="$(asetup 2>&1)"; rc=$?
expect_eq "exits 0" "0" "$rc"
expect_pass "hooks.json is byte-identical" cmp -s "$HOOKS" "$SANDBOX_ROOT/hooks.before"

printf 'reg setup agy, the edges\n'
HAND="env REG_BIN='/opt/other/reg' bash '$CFG/reg-hook.sh'"
jq --arg c "$HAND" '.reg.PreInvocation[0].command = $c' "$HOOKS" > "$HOOKS.tmp" && mv "$HOOKS.tmp" "$HOOKS"
out="$(asetup 2>&1)"; rc=$?
expect_eq "a hand-written reg hook command is a conflict (exit 1)" "1" "$rc"
expect_eq "... left as written" "$HAND" "$(jq -r '.reg.PreInvocation[0].command' "$HOOKS")"
expect_pass "doctor warns that it names a reg that is not there" \
    bash -c "cd '$REPO' && python3 -B '$REG_CLI' doctor 2>&1 | grep -q 'agy-hook: .*not there'"
asetup --force >/dev/null 2>&1
expect_eq "--force rewrites it in place" "$WANT" "$(jq -r '.reg.PreInvocation[0].command' "$HOOKS")"
jq '.reg.enabled = false' "$HOOKS" > "$HOOKS.tmp" && mv "$HOOKS.tmp" "$HOOKS"
expect_pass "doctor warns when the reg hook is switched off" \
    bash -c "cd '$REPO' && python3 -B '$REG_CLI' doctor 2>&1 | grep -q 'agy-hook: .*switched off'"
asetup >/dev/null 2>&1
expect_eq "a re-run leaves it switched off: that is the person's choice" "false" \
    "$(jq -r '.reg.enabled' "$HOOKS")"
printf '{"other": ' > "$SANDBOX_ROOT/bad.json"
mkdir -p "$SANDBOX_ROOT/agybad" && cp "$SANDBOX_ROOT/bad.json" "$SANDBOX_ROOT/agybad/hooks.json"
out="$(asetup --config-dir "$SANDBOX_ROOT/agybad" 2>&1)"; rc=$?
expect_eq "a hooks.json that does not parse is refused (exit 1)" "1" "$rc"
expect_pass "... and left as it was" cmp -s "$SANDBOX_ROOT/agybad/hooks.json" "$SANDBOX_ROOT/bad.json"
expect_pass "... and nothing was linked" test ! -e "$SANDBOX_ROOT/agybad/reg-hook.sh"
cp "$HOOKS" "$SANDBOX_ROOT/hooks.good" && cp "$SANDBOX_ROOT/bad.json" "$HOOKS"
expect_pass "doctor warns that agy's hooks.json cannot be read" \
    bash -c "cd '$REPO' && python3 -B '$REG_CLI' doctor 2>&1 | grep -q 'agy-hook: .*cannot be read'"
cp "$SANDBOX_ROOT/hooks.good" "$HOOKS"
out="$(asetup --config-dir "$SANDBOX_ROOT/agy2" 2>&1)"
expect_pass "--config-dir wins over ~/.gemini/config" test -L "$SANDBOX_ROOT/agy2/reg-hook.sh"
out="$(asetup --config-dir "$SANDBOX_ROOT/agydry" --dry-run 2>&1)"; rc=$?
expect_eq "--dry-run exits 0" "0" "$rc"
expect_pass "--dry-run writes nothing" test ! -e "$SANDBOX_ROOT/agydry"

printf 'the hook script without its CLI\n'
GONE="env REG_BIN='$SANDBOX_ROOT/no-such-reg' PATH=/usr/bin:/bin bash '$CFG/reg-hook.sh'"
out="$(cd "$CFG" && sh -c "$GONE" <<<"$(jq -nc '{hookEventName: "PostToolUse", conversationId: "g1",
    toolCall: {name: "edit_file", args: {Path: "/x"}}}')" 2>/dev/null)"
expect_eq "PostToolUse still answers {}" "{}" "$out"
out="$(cd "$CFG" && sh -c "$GONE" <<<"$(jq -nc '{hookEventName: "PreInvocation", conversationId: "g1",
    invocationNum: 0}')" 2>/dev/null)"
expect_pass "PreInvocation says reg was not consulted" grep -q 'NOT consulted' <<<"$(message "$out")"
expect_pass "... in the strict shape" strict "$out"
out="$(cd "$CFG" && sh -c "$GONE" <<<"$(jq -nc '{hookEventName: "PreInvocation", conversationId: "g1",
    invocationNum: 1}')" 2>/dev/null)"
expect_eq "... once per conversation" "{}" "$out"

test_summary
