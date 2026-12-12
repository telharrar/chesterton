#!/usr/bin/env bash
# Description: reg's records in Hermes Agent: the `chesterton` plugin reg ships
# (integrations/hermes/chesterton) and `reg setup hermes`, which links it
# (ADR-0565).
#
# Hermes's shell hooks can add text only once per turn, before the loop, so an
# edit's records need a Python plugin: `pre_llm_call` answers for the files a
# prompt names, and `transform_tool_result` adds the records to the result of a
# write_file or patch, which names the files it changed by absolute path.
#
# What is pinned, and why each is silent when it breaks:
#   * the result the model reads keeps every field Hermes wrote, with the
#     records beside them: a plugin that broke the JSON would cost the agent
#     the tool's own answer.
#   * the plugin finds its reg (REG_BIN, else the install it is linked into)
#     and says ONCE when it cannot: a plugin that cannot run reg is
#     otherwise indistinguishable from "no record applies".
#   * setup only links; enabling is Hermes's own consent step, and doctor says
#     which of the two is missing.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
REG="$REPO_ROOT/reg.py"
PLUGIN="$REPO_ROOT/integrations/hermes/chesterton"

SANDBOX_ROOT="$(mktemp -d)"
cleanup() { rm -rf "${SANDBOX_ROOT:?}"; return 0; }
trap cleanup EXIT
export XDG_RUNTIME_DIR="$SANDBOX_ROOT/run"; mkdir -m 700 "$XDG_RUNTIME_DIR"
export HOME="$SANDBOX_ROOT/home"; mkdir -p "$HOME"
export HERMES_HOME="$SANDBOX_ROOT/hermes"
export PYTHONDONTWRITEBYTECODE=1
unset REG_BIN TERMINAL_CWD

REPO="$SANDBOX_ROOT/repo"; mkdir -p "$REPO/src"; : > "$REPO/src/loaders.py"; : > "$REPO/README.md"
(cd "$REPO" && git init -q . && python3 -B "$REG_CLI" init >/dev/null 2>&1 \
    && python3 -B "$REG_CLI" new --kind fallback --title "Parser returns empty" \
       --affects 'src/*.py' --disposition accepted --reason "r" --reopen-when "w" >/dev/null 2>&1)
ELSEWHERE="$SANDBOX_ROOT/elsewhere"; mkdir -p "$ELSEWHERE"

# call <plugin dir> <hook> <json kwargs> -> the hook's return, as JSON ("null" for None).
# Loads the plugin as Hermes does -- its register(ctx) -- from a cwd in no repository.
call() {
    (cd "$ELSEWHERE" && python3 -B - "$1" "$2" "$3" <<'PY'
import importlib.util, json, os, sys
plugin, hook, kwargs = sys.argv[1], sys.argv[2], json.loads(sys.argv[3])
spec = importlib.util.spec_from_file_location("chesterton_plugin", os.path.join(plugin, "__init__.py"))
mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)
hooks = {}
class Ctx:
    def register_hook(self, name, fn): hooks[name] = fn
mod.register(Ctx())
print(json.dumps(hooks[hook](**kwargs)))
PY
    )
}
pre() {  # <session> <message> [cwd]
    call "$PLUGIN" pre_llm_call "$(jq -nc --arg s "$1" --arg m "$2" \
        '{session_id: $s, task_id: $s, turn_id: "t", user_message: $m, conversation_history: [],
          is_first_turn: true, model: "m", platform: "cli"}')"
}
transform() {  # <session> <tool> <result json>
    call "$PLUGIN" transform_tool_result "$(jq -nc --arg s "$1" --arg t "$2" --arg r "$3" \
        '{tool_name: $t, args: {path: "x"}, result: $r, task_id: $s, session_id: $s}')"
}
written() { jq -nc --arg p "$1" '{bytes_written: 6, resolved_path: $p, files_modified: [$p]}'; }

printf 'a prompt naming a governed file\n'
out="$(TERMINAL_CWD="$REPO" pre p1 'please tidy src/loaders.py')"
expect_pass "pre_llm_call returns the record as context" \
    grep -q 'Parser returns empty' <<<"$(jq -r '.context // empty' <<<"$out")"
expect_eq "a prompt naming nothing returns None" "null" "$(TERMINAL_CWD="$REPO" pre p2 'hello')"
expect_eq "outside any repository it returns None" "null" "$(TERMINAL_CWD="$ELSEWHERE" pre p3 'src/loaders.py')"

printf 'an edit\n'
out="$(transform e1 write_file "$(written "$REPO/src/loaders.py")")"
res="$(jq -r '.' <<<"$out")"
expect_pass "write_file's result carries the record" \
    grep -q 'Parser returns empty' <<<"$(jq -r '.registry_records // empty' <<<"$res")"
expect_eq "... beside every field Hermes wrote" "6 $REPO/src/loaders.py" \
    "$(jq -r '"\(.bytes_written) \(.files_modified[0])"' <<<"$res")"
out="$(transform e2 patch "$(written "$REPO/src/loaders.py")")"
expect_pass "patch's result does too" grep -q 'Parser returns empty' <<<"$(jq -r '.' <<<"$out")"
expect_eq "a read is left alone" "null" "$(transform e3 read_file "$(written "$REPO/src/loaders.py")")"
expect_eq "an ungoverned file is left alone" "null" "$(transform e4 write_file "$(written "$REPO/README.md")")"
expect_eq "a file in no repository is left alone" "null" \
    "$(transform e5 write_file "$(written "$ELSEWHERE/x.py")")"
expect_eq "a failed write is left alone" "null" \
    "$(transform e6 write_file '{"error": "Permission denied", "files_modified": []}')"
out="$(transform e7 write_file "not json, path $REPO/src/loaders.py")"
expect_eq "a result that is not JSON is left alone" "null" "$out"

printf 'finding reg\n'
LONE="$SANDBOX_ROOT/lone/chesterton"; mkdir -p "$LONE"; cp "$PLUGIN"/* "$LONE"/
lone_pre() {  # <session> -> pre_llm_call's return from a copy outside any reg tree
    call "$LONE" pre_llm_call "$(jq -nc --arg s "$1" \
        '{session_id: $s, task_id: $s, user_message: "tidy src/loaders.py"}')"
}
out="$(REG_BIN="$REG" TERMINAL_CWD="$REPO" lone_pre f1)"
expect_pass "REG_BIN names the reg to run" grep -q 'Parser returns empty' <<<"$out"
out="$(REG_BIN="$SANDBOX_ROOT/no-such-reg" PATH=/usr/bin:/bin TERMINAL_CWD="$REPO" lone_pre f2)"
expect_pass "with no reg to run, it says reg was not consulted" grep -q 'NOT consulted' <<<"$out"
LINKED="$SANDBOX_ROOT/linked"; mkdir -p "$LINKED"; ln -s "$PLUGIN" "$LINKED/chesterton"
out="$(cd "$ELSEWHERE" && TERMINAL_CWD="$REPO" call "$LINKED/chesterton" pre_llm_call \
    '{"session_id": "f3", "task_id": "f3", "user_message": "tidy src/loaders.py"}')"
expect_pass "linked, it runs the reg of the install it links into" grep -q 'Parser returns empty' <<<"$out"

# `reg setup hermes`: the plugin linked under $HERMES_HOME/plugins. Enabling it
# is Hermes's own step.
setup() { python3 -B "$REG_CLI" setup hermes "$@"; }
DEST="$HERMES_HOME/plugins/chesterton"
doctor_line() { (cd "$REPO" && python3 -B "$REG_CLI" doctor 2>&1 | grep 'hermes-plugin:'); }

printf 'reg setup hermes\n'
expect_pass "doctor: not linked is info" grep -q '^\[info\] hermes-plugin: ' <<<"$(doctor_line)"
out="$(setup 2>&1)"; rc=$?
expect_eq "exits 0" "0" "$rc"
expect_pass "the plugin is a link to the shipped one" test "$(readlink "$DEST")" = "$PLUGIN"
expect_pass "it says how to enable it" grep -q 'hermes plugins enable chesterton' <<<"$out"
expect_pass "doctor: linked but not enabled is a warning" \
    grep -q 'hermes-plugin: .*not enabled' <<<"$(doctor_line)"
mkdir -p "$HERMES_HOME"
printf 'model: x\nplugins:\n  enabled:\n    - other\n    - chesterton\n  disabled: []\n' > "$HERMES_HOME/config.yaml"
expect_pass "doctor: linked and enabled is ok" grep -q '^\[ok  \] hermes-plugin: ' <<<"$(doctor_line)"
printf 'plugins:\n  enabled: [other, chesterton]\n  disabled: [chesterton]\n' > "$HERMES_HOME/config.yaml"
expect_pass "doctor: disabled wins over enabled, as in Hermes" \
    grep -q 'hermes-plugin: .*disabled' <<<"$(doctor_line)"
out="$(setup 2>&1)"; rc=$?
expect_eq "a re-run exits 0" "0" "$rc"
expect_pass "... and changes nothing" grep -q 'everything unchanged' <<<"$out"
rm "$DEST"; mkdir -p "$DEST"; : > "$DEST/mine.py"
out="$(setup 2>&1)"; rc=$?
expect_eq "a real directory there is a conflict (exit 1)" "1" "$rc"
expect_pass "... left as it was" test -f "$DEST/mine.py"
setup --force >/dev/null 2>&1
expect_pass "--force links it and moves yours aside" test -L "$DEST"
expect_eq "... kept, not deleted" "1" "$(find "$HERMES_HOME/plugins" -maxdepth 1 -name 'chesterton.reg-replaced-*' | wc -l | tr -d ' ')"
out="$(setup --config-dir "$SANDBOX_ROOT/h2" 2>&1)"
expect_pass "--config-dir wins over HERMES_HOME" test -L "$SANDBOX_ROOT/h2/plugins/chesterton"
out="$(setup --config-dir "$SANDBOX_ROOT/hdry" --dry-run 2>&1)"; rc=$?
expect_eq "--dry-run exits 0" "0" "$rc"
expect_pass "--dry-run writes nothing" test ! -e "$SANDBOX_ROOT/hdry"
rm "$DEST"; ln -s "$SANDBOX_ROOT/gone" "$DEST"
expect_pass "doctor: a dangling link is a warning" grep -q 'hermes-plugin: .*gone' <<<"$(doctor_line)"

test_summary
