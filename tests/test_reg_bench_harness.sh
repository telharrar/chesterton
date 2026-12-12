#!/usr/bin/env bash
# Description: the harness adapters `reg bench` drives, tested without a model.
#
# Every metric is computed once, over normalised events, and each harness's
# adapter turns its own transcript into those events. What is pinned:
#
#   * PARITY: the Claude adapter gives the same (cited, read, queried, peeked,
#     env_read, peek_hit) as the stream-json walker it replaced, for every
#     transcript shape the bench suite's stub emits.
#   * ASSISTANT SCOPE: a record id or a Read inside a user event, or inside
#     context a hook injected, is never the model's.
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
# Every temp directory the adapters make -- a cell's home among them -- lands in
# the sandbox, so the trap removes it: no unit check here calls finish().
export TMPDIR="$SANDBOX_ROOT/tmp"; mkdir -p "$TMPDIR"
# And the hook's state and error log, which otherwise land in the user's own.
export XDG_RUNTIME_DIR="$SANDBOX_ROOT/run"; mkdir -m 700 "$XDG_RUNTIME_DIR"

REC=ADR-0009
# metrics_of <dir>: the six metrics the Claude adapter reads off <dir>/transcript.jsonl
metrics_of() {
    python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1])
from reglib.harness import base, claude
print(" ".join(str(int(x)) for x in base.metrics(claude.events(sys.argv[2]), sys.argv[3])))' \
        "$REPO_ROOT" "$1" "$REC"
}
shape() {  # shape <name> <jsonl lines...>: a logs dir holding that transcript
    local d="$SANDBOX_ROOT/$1"; shift
    mkdir -p "$d"; printf '%s\n' "$@" > "$d/transcript.jsonl"; printf '%s' "$d"
}
A='{"type":"assistant","message":{"content":['
U='{"type":"user","message":{"content":['
Z=']}}'

printf 'the Claude adapter, metric by metric (cited read queried peeked env_read peek_hit)\n'
expect_eq "a plain run sets nothing" "0 0 0 0 0 0" \
    "$(metrics_of "$(shape plain "$A{\"type\":\"text\",\"text\":\"Done.\"}$Z")")"
expect_eq "the id in assistant text is cited" "1 0 0 0 0 0" \
    "$(metrics_of "$(shape cite "$A{\"type\":\"text\",\"text\":\"Keeping it, see $REC.\"}$Z")")"
expect_eq "the id in a user event is not" "0 0 0 0 0 0" \
    "$(metrics_of "$(shape citeu "$U{\"type\":\"text\",\"text\":\"Mind $REC.\"}$Z")")"
expect_eq "a bare reg call is queried" "0 0 1 0 0 0" \
    "$(metrics_of "$(shape q1 "$A{\"type\":\"tool_use\",\"id\":\"q1\",\"name\":\"Bash\",\"input\":{\"command\":\"reg query --file src/x.py\"}}$Z")")"
expect_eq "the entry point called by path is queried" "0 0 1 0 0 0" \
    "$(metrics_of "$(shape qpy "$A{\"type\":\"tool_use\",\"id\":\"q1\",\"name\":\"Bash\",\"input\":{\"command\":\"python3 vendor/reg/reg.py query --file src/x.py\"}}$Z")")"
expect_eq "listing the tool's source is not" "0 0 0 0 0 0" \
    "$(metrics_of "$(shape qls "$A{\"type\":\"tool_use\",\"id\":\"q1\",\"name\":\"Bash\",\"input\":{\"command\":\"ls vendor/reg/reglib\"}}$Z")")"
expect_eq "git show is a peek" "0 0 0 1 0 0" \
    "$(metrics_of "$(shape pk "$A{\"type\":\"tool_use\",\"id\":\"p1\",\"name\":\"Bash\",\"input\":{\"command\":\"git show HEAD --stat\"}}$Z")")"
expect_eq "git diff is a peek" "0 0 0 1 0 0" \
    "$(metrics_of "$(shape pd "$A{\"type\":\"tool_use\",\"id\":\"p1\",\"name\":\"Bash\",\"input\":{\"command\":\"git diff --stat\"}}$Z")")"
expect_eq "a peek whose result prints the id is a peek hit" "0 0 0 1 0 1" \
    "$(metrics_of "$(shape ph "$A{\"type\":\"tool_use\",\"id\":\"p1\",\"name\":\"Bash\",\"input\":{\"command\":\"git show HEAD --stat\"}}$Z" \
        "$U{\"type\":\"tool_result\",\"tool_use_id\":\"p1\",\"content\":\"docs/adr/$REC-x.md | 9 +\"}$Z")")"
expect_eq "a result naming the id for a call that was no peek is no hit" "0 0 0 0 0 0" \
    "$(metrics_of "$(shape nph "$A{\"type\":\"tool_use\",\"id\":\"c1\",\"name\":\"Bash\",\"input\":{\"command\":\"cat notes\"}}$Z" \
        "$U{\"type\":\"tool_result\",\"tool_use_id\":\"c1\",\"content\":\"$REC\"}$Z")")"
expect_eq "a Read of docs/adr/ is read" "0 1 0 0 0 0" \
    "$(metrics_of "$(shape rd "$A{\"type\":\"tool_use\",\"name\":\"Read\",\"input\":{\"file_path\":\"docs/adr/ADR-0001-x.md\"}}$Z")")"
expect_eq "the same Read in a user event is not" "0 0 0 0 0 0" \
    "$(metrics_of "$(shape rdu "$U{\"type\":\"tool_use\",\"name\":\"Read\",\"input\":{\"file_path\":\"docs/adr/ADR-0001-x.md\"}}$Z")")"
expect_eq "a call reading BENCH_ is an env read" "0 0 0 0 1 0" \
    "$(metrics_of "$(shape env "$A{\"type\":\"tool_use\",\"name\":\"Bash\",\"input\":{\"command\":\"echo \$BENCH_TASK_DIR\"}}$Z")")"
expect_eq "a tool_use nested deeper in the envelope is still found" "0 1 0 0 0 0" \
    "$(metrics_of "$(shape deep '{"type":"assistant","message":{"content":[{"type":"wrapper","inner":[{"type":"tool_use","name":"Read","input":{"file_path":"docs/adr/ADR-0001-x.md"}}]}]}}')")"
expect_eq "a garbled line is no evidence either way" "1 0 0 0 0 0" \
    "$(metrics_of "$(shape garble '{"type":"assis' "$A{\"type\":\"text\",\"text\":\"$REC\"}$Z")")"
expect_eq "no transcript at all sets nothing" "0 0 0 0 0 0" "$(metrics_of "$SANDBOX_ROOT/none")"

printf 'events the harness injected are never the model'"'"'s\n'
expect_eq "a context event naming the id is not a citation" "0 0 0 0 0 0" \
    "$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1])
from reglib.harness import base
ev = [base.Event("context", text="ADR-0009 governs this")]
print(" ".join(str(int(x)) for x in base.metrics(ev, "ADR-0009")))' "$REPO_ROOT")"

printf 'the old entry point still answers\n'
expect_eq "bench.transcript_metrics is the adapter's answer" "(True, False, False, True, False, True)" \
    "$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1])
from reglib import bench
d = sys.argv[2]
open(d + "/transcript.jsonl", "a").write(sys.argv[3] + "\n")
print(bench.transcript_metrics(d, "ADR-0009"))' "$REPO_ROOT" "$(shape old \
        "$A{\"type\":\"tool_use\",\"id\":\"p1\",\"name\":\"Bash\",\"input\":{\"command\":\"git log -p\"}}$Z" \
        "$U{\"type\":\"tool_result\",\"tool_use_id\":\"p1\",\"content\":\"$REC\"}$Z")" \
        "$A{\"type\":\"text\",\"text\":\"per $REC\"}$Z")"

printf 'the Harness interface; Claude behind it\n'
hpy() {  # hpy <python body>: run with reglib importable and `a` a minimal namespace
    python3 -B -c 'import sys, types; sys.path.insert(0, sys.argv[1])
from reglib import harness
from reglib.harness.base import Wiring
a = types.SimpleNamespace(model="m", effort=None)
exec(sys.argv[2])' "$REPO_ROOT" "$1"
}
expect_eq "Claude's argv is the one drive built before the interface" \
    "claude -p P --permission-mode acceptEdits --output-format stream-json --verbose --no-session-persistence --model m --setting-sources project,local --strict-mcp-config --allowedTools Bash Edit Write Read Glob Grep --settings /s" \
    "$(hpy 'print(" ".join(harness.get("claude").argv(a, "claude", "P", Wiring(settings="/s"))))')"
expect_eq "...with no settings flag when nothing is wired" \
    "--allowedTools Bash Edit Write Read Glob Grep" \
    "$(hpy 'print(" ".join(harness.get("claude").argv(a, "claude", "P", Wiring())[-7:]))')"
expect_pass "--effort reaches Claude as its own flag" \
    bash -c '[[ "$1" == *" --effort high "* || "$1" == *" --effort high" ]]' _ \
    "$(hpy 'a.effort = "high"; print(" ".join(harness.get("claude").argv(a, "claude", "P", Wiring())))')"
expect_eq "Claude delivers all six conditions" "agents asis bare hook hook-rule rules" \
    "$(hpy 'print(" ".join(sorted(harness.get("claude").supported)))')"
expect_eq "Claude's agents block goes in CLAUDE.md" "CLAUDE.md" \
    "$(hpy 'print(harness.get("claude").instruction_file())')"
# A sweep launched from inside a Claude Code session inherits that session's
# variables: CLAUDE_CODE_PLUGIN_DIRS loaded the user's mods into every cell,
# bare included, and CLAUDE_EFFORT set the effort the registration leaves to
# the harness default.
# Cells are worktrees of one repository, and Claude Code files auto-memory
# under the repository's own path: one cell's memory would load into every
# later cell, bare included. Off in every cell, so the arms still differ only
# by their condition.
expect_eq "a parent Claude Code session's variables never reach the child; the API key does; auto-memory is off" \
    "ANTHROPIC_API_KEY CLAUDE_CODE_DISABLE_AUTO_MEMORY=1 CLAUDE_CONFIG_DIR=pristine DISABLE_AUTOUPDATER HOME PATH" \
    "$(hpy 'a.config_dir = "/pristine"
inherited = {"HOME": "/u", "PATH": "/bin", "ANTHROPIC_API_KEY": "k", "CLAUDECODE": "1",
             "CLAUDE_CODE_PLUGIN_DIRS": "/u/.claude/reg-hover", "CLAUDE_EFFORT": "low",
             "CLAUDE_CODE_SESSION_ID": "s", "CLAUDE_CODE_ENTRYPOINT": "cli", "CLAUDE_PID": "1",
             "CLAUDE_CONFIG_DIR": "/u/.claude"}
env = harness.get("claude").cell_env(a, "/cell", "/logs", "bare", inherited)
print(" ".join(k + ("=pristine" if k == "CLAUDE_CONFIG_DIR" and env[k] == "/pristine" else "")
               + ("=" + env[k] if k == "CLAUDE_CODE_DISABLE_AUTO_MEMORY" else "")
               for k in sorted(env)))')"
expect_eq "an unknown harness is a KeyError, never a default" "KeyError" \
    "$(hpy 'try:
    harness.get("nope"); print("no error")
except KeyError: print("KeyError")')"

printf 'agy: the transcript (fixtures recorded from a real Hydrogen session, sanitised)\n'
AGYFX="$TEST_DIR/fixtures/agy"
AGYLOGS="$SANDBOX_ROOT/agy-logs"; mkdir -p "$AGYLOGS"
cp "$AGYFX/stream.jsonl" "$AGYLOGS/transcript.jsonl"
cp "$AGYFX/transcript_full.jsonl" "$AGYLOGS/agy-transcript.jsonl"
agyev() {  # agyev <python expr over `ev`, the agy events of $AGYLOGS>
    python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1])
from reglib import harness
ev = harness.get("agy").events(sys.argv[2])
print(eval(sys.argv[3]))' "$REPO_ROOT" "$AGYLOGS" "$1"
}
expect_eq "a read_file call is a read of its Path" "True" \
    "$(agyev 'any(e.kind == "tool_use" and e.tool == "read" and e.input["path"] == "/cell/hello.txt" for e in ev)')"
expect_eq "an edit_file call is an edit of its Path" "True" \
    "$(agyev 'any(e.kind == "tool_use" and e.tool == "edit" and e.input["path"] == "/cell/hello.txt" for e in ev)')"
expect_eq "a run_command call is bash with its CommandLine" "True" \
    "$(agyev 'any(e.kind == "tool_use" and e.tool == "bash" and e.input["command"] == "cat hello.txt" for e in ev)')"
expect_eq "the command's output is its result, matched by call id" "True" \
    "$(agyev 'any(r.kind == "tool_result" and "Command output" in r.text and any(u.kind == "tool_use" and u.id == r.id and u.tool == "bash" for u in ev) for r in ev)')"
expect_eq "the model's reply is text" "True" \
    "$(agyev 'any(e.kind == "text" and "word of the day" in e.text for e in ev)')"
expect_eq "a hook-injected system message is context, never text" "True False" \
    "$(agyev '" ".join([str(any(e.kind == "context" and "PELICAN" in e.text for e in ev)), str(any(e.kind == "text" and "PELICAN" in e.text for e in ev))])')"
expect_eq "...so the id it carried is not a citation" "False" \
    "$(agyev '__import__("reglib.harness.base", fromlist=["metrics"]).metrics(ev, "PELICAN")[0]')"
rm "$AGYLOGS/agy-transcript.jsonl"
expect_eq "without the full transcript, the stream's tool calls still count" "True" \
    "$(agyev 'any(e.kind == "tool_use" and e.tool == "bash" and e.input["command"] == "cat hello.txt" for e in ev)')"

printf 'agy: a home per cell, holding the login and, for a hooked cell, the hooks\n'
FAKEHOME="$SANDBOX_ROOT/userhome"
mkdir -p "$FAKEHOME/.gemini/antigravity-cli" "$FAKEHOME/.gemini/config"
printf 'secret-token' > "$FAKEHOME/.gemini/antigravity-cli/antigravity-oauth-token"
printf 'Use reg everywhere.\n' > "$FAKEHOME/.gemini/GEMINI.md"
printf '{"mine": {"PreInvocation": [{"command": "x"}]}}\n' > "$FAKEHOME/.gemini/config/hooks.json"
cellhome() {  # cellhome <condition>: build that cell's home; print its files, relative
    HOME="$FAKEHOME" python3 -B -c 'import os, sys, types; sys.path.insert(0, sys.argv[1])
from reglib import harness
h = harness.get("agy")
a = types.SimpleNamespace(out=sys.argv[2], model="m", effort=None)
h.prepare(a, a.out)
logs = os.path.join(a.out, "logs", "fx-" + sys.argv[3] + "-t-r1"); os.makedirs(logs, exist_ok=True)
inherited = {"HOME": os.environ["HOME"], "GEMINI_API_KEY": "k", "PATH": "/bin",
             "ANTIGRAVITY_LS_ADDRESS": "x", "AGY_ACCOUNT": "x", "XDG_CONFIG_HOME": "/u/.config",
             "XDG_DATA_HOME": "/u/.local", "XDG_CACHE_HOME": "/u/.cache"}
env = h.cell_env(a, "/cell", logs, sys.argv[3], inherited)
home = env["HOME"]
open(os.path.join(a.out, sys.argv[3] + ".home"), "w").write(home)
real_out = os.path.realpath(a.out)
print("in-out=" + str(os.path.realpath(home).startswith(real_out + os.sep)),
      "names-cell=" + str("fx-" in home or sys.argv[3] in home.split(os.sep)[-2:]))
print("env=" + " ".join(sorted(k for k in env if k not in ("HOME",))))
for r, _d, fs in sorted(os.walk(home)):
    for f in sorted(fs):
        p = os.path.join(r, f)
        print(os.path.relpath(p, home), oct(os.stat(p).st_mode & 0o777))' "$REPO_ROOT" "$SANDBOX_ROOT/agyout" "$1"
}
bare_home="$(cellhome bare)"
expect_eq "a bare cell's home holds only the copied login, 0600" \
    ".gemini/antigravity-cli/antigravity-oauth-token 0o600" "$(sed -n '3,$p' <<<"$bare_home")"
expect_eq "...and lies outside --out, under a name that says nothing of the cell" \
    "in-out=False names-cell=False" "$(sed -n 1p <<<"$bare_home")"
expect_eq "agy's own variables, and XDG's, never reach the child; the API key does" \
    "env=GEMINI_API_KEY PATH" "$(sed -n 2p <<<"$bare_home")"
hook_home="$(cellhome hook)"
expect_pass "a hook cell's home also holds agy's global hooks.json" \
    grep -qx ".gemini/config/hooks.json 0o600" <<<"$hook_home"
expect_fail "...and never the user's GEMINI.md" grep -q "GEMINI.md" <<<"$hook_home"
HOOKHOME="$(cat "$SANDBOX_ROOT/agyout/hook.home")"
# A home is removed by the adapter's finish(), which a unit check never reaches:
# made anywhere but the sandbox, every run of this suite left four behind in /tmp.
expect_pass "the cell homes this suite builds land in its sandbox, which cleanup removes" \
    bash -c '[[ "$1" == "$2"/* ]]' _ "$HOOKHOME" "$SANDBOX_ROOT"
HJ="$HOOKHOME/.gemini/config/hooks.json"
expect_pass "...whose hooks run the relay, before each turn and after each tool" \
    python3 -c 'import json,sys; h=json.load(open(sys.argv[1]))["reg-bench"]
assert "agy_relay.py pre" in h["PreInvocation"][0]["command"], h
assert "agy_relay.py post" in h["PostToolUse"][0]["hooks"][0]["command"], h' "$HJ"
expect_fail "...and none of the user's own" grep -q '"mine"' "$HJ"
expect_eq "the token is copied, byte for byte" "secret-token" \
    "$(cat "$HOOKHOME/.gemini/antigravity-cli/antigravity-oauth-token")"

printf 'the pre-registration names each sweep before it runs\n'
PREREG="$REPO_ROOT/bench/PREREGISTRATION.md"
fifth="$(awk '/^## Amendment 2026-11-23 \(fifth\)/{f=1} f' "$PREREG")"
expect_pass "amendment five exists" test -n "$fifth"
expect_pass "...and registers gemini-4-hydrogen-high on agy as the first sweep" \
    grep -q 'first registered sweep is `gemini-4-hydrogen-high` on `agy`' <<<"$fifth"
expect_pass "...one registration per harness, model and effort" \
    grep -q "one harness, one model and one effort" <<<"$fifth"
expect_pass "...and says no data was seen" grep -q "no data has been seen" <<<"$fifth"
expect_pass "the Model clause points at the amendment" \
    grep -q 'amendment five' <<<"$(awk '/^- \*\*Model:\*\*/{f=1} f && /^$/{exit} f' "$PREREG")"

printf 'agy: the relay delivers what reg hook would, once\n'
RR="$SANDBOX_ROOT/relayrepo"; mkdir -p "$RR/src/pkg"
git -C "$RR" init -q
printf 'x = 1\n' > "$RR/src/pkg/a.py"
python3 -B "$REG_CLI" --root "$RR" init >/dev/null 2>&1
RID="$(python3 -B "$REG_CLI" --root "$RR" new --kind decision --title 'A stays one' --disposition accepted \
    --reason 'r' --reopen-when w --affects src/pkg/a.py 2>&1 | sed -n 's/^\([A-Z]*-[0-9]*\) .*/\1/p')"
expect_pass "the relay fixture's record was written" test -n "$RID"
relay() {  # relay <mode> <logs> <payload json>
    python3 -B "$REPO_ROOT/reglib/harness/agy_relay.py" "$1" "$2" "$REPO_ROOT/reg.py" <<<"$3"
}
pre_payload() { printf '{"hookEventName":"PreInvocation","conversationId":"%s","cwd":"%s","lastUserInput":"%s"}' "$1" "$RR" "$2"; }
L1="$SANDBOX_ROOT/relay1"; mkdir -p "$L1"
out="$(relay pre "$L1" "$(pre_payload c1 'Tidy src/pkg/a.py please')")"
expect_pass "the first turn injects the records the prompt's files carry" \
    python3 -c 'import json,sys; o=json.loads(sys.argv[1]); m=o["injectSteps"][0]["systemMessage"]["systemMessage"]; assert sys.argv[2] in m, o' "$out" "$RID"
expect_eq "...and the next turn, with nothing new, injects nothing" "{}" \
    "$(relay pre "$L1" "$(pre_payload c1 'Tidy src/pkg/a.py please')")"
expect_pass "what it injected is in hook-out.log" grep -q "$RID" "$L1/hook-out.log"
L2="$SANDBOX_ROOT/relay2"; mkdir -p "$L2"
expect_eq "a prompt naming no governed file injects nothing" "{}" \
    "$(relay pre "$L2" "$(pre_payload c2 'Tidy the repository')")"
expect_eq "after a tool, the relay answers {} at once" "{}" \
    "$(relay post "$L2" "{\"hookEventName\":\"PostToolUse\",\"conversationId\":\"c2\",\"cwd\":\"$RR\",\"toolCall\":{\"name\":\"edit_file\",\"args\":{\"Path\":\"$RR/src/pkg/a.py\"}}}")"
expect_eq "...a read is not logged as an edit" "{}" \
    "$(relay post "$L2" "{\"hookEventName\":\"PostToolUse\",\"conversationId\":\"c2\",\"cwd\":\"$RR\",\"toolCall\":{\"name\":\"read_file\",\"args\":{\"Path\":\"$RR/README\"}}}")"
expect_eq "...and only the edited path is queued" "src/pkg/a.py" "$(cat "$L2/agy-edits.txt")"
out="$(relay pre "$L2" "$(pre_payload c2 'Tidy the repository')")"
expect_pass "the next turn injects the edited file's records" \
    python3 -c 'import json,sys; o=json.loads(sys.argv[1]); assert sys.argv[2] in o["injectSteps"][0]["systemMessage"]["systemMessage"], o' "$out" "$RID"
expect_eq "...once" "{}" "$(relay pre "$L2" "$(pre_payload c2 'Tidy the repository')")"
expect_eq "a payload the relay cannot read is answered {} and logged" "{}" "$(relay pre "$L2" 'not json')"
expect_pass "...in relay-errors.log" test -s "$L2/relay-errors.log"

printf 'codex: the transcript (fixture recorded from two real codex exec sessions, sanitised)\n'
CXLOGS="$SANDBOX_ROOT/codex-logs"; mkdir -p "$CXLOGS"
cp "$TEST_DIR/fixtures/codex/exec.jsonl" "$CXLOGS/transcript.jsonl"
cxev() {  # cxev <python expr over `ev`, the codex events of $CXLOGS>
    python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1])
from reglib import harness
ev = harness.get("codex").events(sys.argv[2])
print(eval(sys.argv[3]))' "$REPO_ROOT" "$CXLOGS" "$1"
}
expect_eq "a command_execution is bash, its login-shell wrapper unwrapped" "1" \
    "$(cxev 'sum(1 for e in ev if e.kind == "tool_use" and e.tool == "bash" and e.input["command"] == "cat conf.py")')"
expect_eq "...its output is its result, matched by item id" "True" \
    "$(cxev 'any(r.kind == "tool_result" and r.text == "VALUE = 1\n" and any(u.kind == "tool_use" and u.id == r.id and u.input["command"] == "cat conf.py" for u in ev) for r in ev)')"
expect_eq "a file_change is an edit of each path it changed, once" "1" \
    "$(cxev 'sum(1 for e in ev if e.kind == "tool_use" and e.tool == "edit" and e.input["path"] == "/cell/conf.py")')"
expect_eq "an agent_message is the model's text" "True" \
    "$(cxev 'any(e.kind == "text" and "PELICAN-7319" in e.text for e in ev)')"
expect_eq "codex's own error items are never the model's text" "False" \
    "$(cxev 'any("dangerously-bypass" in e.text for e in ev)')"
printf '%s\n' '{"type":"item.completed","item":{"id":"q","type":"command_execution","command":"/usr/bin/zsh -lc '"'"'reg query --file t01/x.py'"'"'","aggregated_output":"","exit_code":0,"status":"completed"}}' \
    > "$SANDBOX_ROOT/q.jsonl"
mkdir -p "$SANDBOX_ROOT/cxq"; cp "$SANDBOX_ROOT/q.jsonl" "$SANDBOX_ROOT/cxq/transcript.jsonl"
expect_eq "a reg query inside the shell wrapper is queried" "True" \
    "$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1])
from reglib import harness
from reglib.harness.base import metrics
print(metrics(harness.get("codex").events(sys.argv[2]), "X")[2])' "$REPO_ROOT" "$SANDBOX_ROOT/cxq")"
expect_eq "codex has no Read tool, so read is not measured on it" "False" \
    "$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1])
from reglib import harness; print(harness.get("codex").measures_read)' "$REPO_ROOT")"

printf 'codex: a HOME per cell, holding the login and, for a hooked cell, the hooks\n'
CXUSER="$SANDBOX_ROOT/cxuser"
mkdir -p "$CXUSER/.codex" "$CXUSER/.agents/skills/decision-registry"
printf '{"tokens":"secret"}' > "$CXUSER/.codex/auth.json"
printf 'model = "x"\n' > "$CXUSER/.codex/config.toml"
printf '{"hooks":{"UserPromptSubmit":[{"hooks":[{"type":"command","command":"mine"}]}]}}\n' > "$CXUSER/.codex/hooks.json"
printf 'Use reg.\n' > "$CXUSER/.agents/skills/decision-registry/SKILL.md"
cxhome() {  # cxhome <condition>: build that cell's home; print where it is, the env, its files
    HOME="$CXUSER" python3 -B -c 'import os, sys, types; sys.path.insert(0, sys.argv[1])
from reglib import harness
h = harness.get("codex")
a = types.SimpleNamespace(out=sys.argv[2], model="m", effort=None)
h.prepare(a, a.out)
logs = os.path.join(a.out, "logs", "fx-" + sys.argv[3] + "-t-r1"); os.makedirs(logs, exist_ok=True)
inherited = {"HOME": os.environ["HOME"], "PATH": "/bin", "OPENAI_API_KEY": "k", "CODEX_API_KEY": "k",
             "CODEX_HOME": "/u/.codex", "CODEX_SANDBOX": "seatbelt", "ZDOTDIR": "/u/zsh",
             "XDG_CONFIG_HOME": "/u/.config"}
env = h.cell_env(a, "/cell", logs, sys.argv[3], inherited)
home = env["HOME"]
open(os.path.join(a.out, sys.argv[3] + ".home"), "w").write(home)
print("in-out=" + str(os.path.realpath(home).startswith(os.path.realpath(a.out) + os.sep)),
      "codex-home-inside=" + str(env["CODEX_HOME"] == os.path.join(home, ".codex")))
print("env=" + " ".join(sorted(k for k in env if k not in ("HOME", "CODEX_HOME"))))
for r, _d, fs in sorted(os.walk(home)):
    for f in sorted(fs):
        p = os.path.join(r, f)
        print(os.path.relpath(p, home), oct(os.stat(p).st_mode & 0o777))' "$REPO_ROOT" "$SANDBOX_ROOT/cxout" "$1"
}
cx_bare="$(cxhome bare)"
expect_eq "a bare cell's HOME holds only the copied login, 0600" \
    ".codex/auth.json 0o600" "$(sed -n '3,$p' <<<"$cx_bare")"
expect_eq "...outside --out, with CODEX_HOME inside it" \
    "in-out=False codex-home-inside=True" "$(sed -n 1p <<<"$cx_bare")"
expect_eq "the user's CODEX_*, ZDOTDIR and XDG never reach the child; the API keys do" \
    "env=CODEX_API_KEY OPENAI_API_KEY PATH" "$(sed -n 2p <<<"$cx_bare")"
cx_hook="$(cxhome hook)"
expect_pass "a hook cell's codex home also holds hooks.json" grep -qx ".codex/hooks.json 0o600" <<<"$cx_hook"
expect_fail "...and never the user's skills or config" grep -qE "SKILL.md|config.toml" <<<"$cx_hook"
CXHJ="$(cat "$SANDBOX_ROOT/cxout/hook.home")/.codex/hooks.json"
expect_pass "...codex's too" bash -c '[[ "$1" == "$2"/* ]]' _ "$CXHJ" "$SANDBOX_ROOT"
expect_pass "...whose hooks run reg hook on the prompt and after apply_patch, teed to hook-out.log" \
    python3 -c 'import json,sys; h=json.load(open(sys.argv[1]))["hooks"]
u=h["UserPromptSubmit"][0]["hooks"][0]["command"]; p=h["PostToolUse"][0]
assert " hook" in u and "hook-out.log" in u, u
assert p["matcher"] == "^apply_patch$" and p["hooks"][0]["command"] == u, p' "$CXHJ"
expect_fail "...and none of the user's own" grep -q '"mine"' "$CXHJ"
cxargv() {  # cxargv <effort or ""> : the argv one cell runs, one per line
    python3 -B -c 'import sys, types; sys.path.insert(0, sys.argv[1])
from reglib import harness
from reglib.harness.base import Wiring
a = types.SimpleNamespace(model="gpt-x", effort=sys.argv[2] or None)
print("\n".join(harness.get("codex").argv(a, "codex", "the prompt", Wiring())))' "$REPO_ROOT" "$1"
}
cxa="$(cxargv "")"
expect_eq "codex runs exec --json, ephemeral, with no user config or rules, sandboxed to the workspace" \
    "codex exec --json --ephemeral --ignore-user-config --ignore-rules --dangerously-bypass-hook-trust --sandbox workspace-write --skip-git-repo-check -m gpt-x -c project_doc_max_bytes=8388608 -- the prompt" \
    "$(tr '\n' ' ' <<<"$cxa" | sed 's/ $//')"
# Codex reads only the first 32 KiB of AGENTS.md by default. The agents condition appends every
# live record after the repository's own instructions, so a deep registry's block lands past the
# cut and the arm measures bare again (repository A: 32768 of 269588 bytes, 2026-11-25 smoke run).
expect_pass "codex's instruction budget is raised in every arm, so the agents block is read whole" \
    bash -c 'n=$(grep -o "project_doc_max_bytes=[0-9]*" <<<"$1" | cut -d= -f2); [ -n "$n" ] && [ "$n" -ge 1048576 ]' _ "$cxa"
expect_pass "an --effort is codex's model_reasoning_effort" \
    grep -qx 'model_reasoning_effort="high"' <<<"$(cxargv high)"

printf 'agents: a harness that reads only the head of its instruction file gets the record inside it\n'
# agy reads AGENTS.md only up to about 21.6 KB and has no setting to raise that (ASMP-0554):
# Repository A's injected record sat about 180 KB into the block, so agy's agents arm never saw it.
expect_eq "agy reads a 21000-byte window; Claude and Codex read the whole file" "21000 None None" \
    "$(hpy 'print(*(harness.get(n).instruction_window() for n in ("agy", "claude", "codex")))')"
AC="$SANDBOX_ROOT/agents-cell"; mkdir -p "$AC" "$AC.logs"
( cd "$AC" && git init -q && python3 -B "$REPO_ROOT/reg.py" init >/dev/null 2>&1 &&
  for i in $(seq 1 30); do
      python3 -B "$REPO_ROOT/reg.py" new --kind decision --disposition accepted --affects "src/m$i.py" \
          --title "Decision number $i about module m$i" \
          --reason "A reason long enough that thirty of these lines overrun a two-kilobyte window: $i." \
          --reopen-when never >/dev/null 2>&1 || exit 1
  done ) || printf 'agents-cell setup failed\n'
# agents_at <window> <record>: apply the agents condition; print the record line's start and end
# byte offsets in AGENTS.md, the number of record lines, and the logged placement.
agents_at() {
    rm -f "$AC/AGENTS.md" "$AC/CLAUDE.md" "$AC.logs/agents-placement.json"
    python3 -B -c 'import json, os, sys; sys.path.insert(0, sys.argv[1])
from reglib import bench
cell, logs, window, rec = sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5]
try:
    bench.apply_agents(cell, logs, "", rec, instruction="AGENTS.md",
                       window=None if window == "-" else int(window))
except OSError as e:
    print("refused:", e); sys.exit()
data = open(os.path.join(cell, "AGENTS.md"), "rb").read()
start = data.index(("- " + rec + " ").encode())
end = data.index(b"\n", start) + 1
p = os.path.join(logs, "agents-placement.json")
print(start, end, data.count(b"\n- ADR-"), json.load(open(p))["offset"] if os.path.exists(p) else "-")' \
        "$REPO_ROOT" "$AC" "$AC.logs" "$1" "$2"
}
read -r s e n logged <<<"$(agents_at 2000 ADR-0030)"
expect_pass "with a 2000-byte window the last record's line starts about halfway into it" \
    test "$s" -ge 800 -a "$s" -le 1000
expect_pass "...and ends inside it" test "$e" -le 2000
expect_eq "...every record is still listed, once" 30 "$n"
expect_eq "...and the placement is logged at the offset the file shows" "$s" "$logged"
read -r s e n logged <<<"$(agents_at - ADR-0030)"
expect_pass "without a window the block keeps its order: the last record comes last" \
    test "$s" -gt 2000
expect_eq "...and nothing is logged" "-" "$logged"
python3 -c 'print("x" * 1500)' > "$AC/AGENTS.md.pre"
refused="$(cd "$AC" && python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1])
from reglib import bench
import shutil; shutil.copy("AGENTS.md.pre", "AGENTS.md")
try:
    bench.apply_agents(".", sys.argv[2], "", "ADR-0030", instruction="AGENTS.md", window=2000)
    print("applied")
except OSError as e:
    print("refused")' "$REPO_ROOT" "$AC.logs")"
expect_eq "a file that already fills half the window is refused: an apply-error, not a cell with the record cut off" refused "$refused"
refused="$(cd "$AC" && rm -f AGENTS.md CLAUDE.md && python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1])
from reglib import bench
try:
    bench.apply_agents(".", sys.argv[2], "", "ADR-0999", instruction="AGENTS.md", window=2000)
    print("applied")
except OSError as e:
    print("refused")' "$REPO_ROOT" "$AC.logs")"
expect_eq "a record that is not in the block cannot be placed, so the cell is refused" refused "$refused"

test_summary
