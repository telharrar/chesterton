#!/usr/bin/env bash
# Description: the repository is a Claude Code marketplace holding one plugin,
# itself, and the plugin's hook delivers records with nothing else installed
# (ADR-0523).
#
# What is pinned, and why each is silent when it breaks:
#   * the hook WORKS from the plugin root alone: a command naming a reg or a
#     script that is not there exits 0 and injects nothing, which reads as "no
#     records apply". So the suite runs the declared command, with no reg on
#     PATH and REG_BIN unset, and looks for additionalContext.
#   * the plugin declares the same events and matcher as `reg setup claude`:
#     one that drifted would deliver on some edits and not others.
#   * the names agree: the marketplace entry, the plugin, and the name reg
#     doctor looks for in enabledPlugins.
#   * every path a manifest names stays inside the plugin, where Claude Code's
#     copy can reach it.
# `claude plugin validate` runs where the claude CLI is installed, and the run
# says so when it is not.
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
export PYTHONDONTWRITEBYTECODE=1

MARKET="$REPO_ROOT/.claude-plugin/marketplace.json"
PLUGIN="$REPO_ROOT/.claude-plugin/plugin.json"

printf 'the manifests\n'
expect_pass "marketplace.json parses" jq -e . "$MARKET"
expect_pass "plugin.json parses" jq -e . "$PLUGIN"
name="$(jq -r .name "$PLUGIN")"
expect_eq "the marketplace lists exactly one plugin" "1" "$(jq '.plugins | length' "$MARKET")"
expect_eq "...named as the plugin names itself" "$name" "$(jq -r '.plugins[0].name' "$MARKET")"
expect_eq "...whose source is the repository root" "./" "$(jq -r '.plugins[0].source' "$MARKET")"
doctor_name="$(sed -n 's/^PLUGIN_NAME = "\(.*\)"$/\1/p' "$REPO_ROOT/reglib/doctor.py")"
expect_eq "reg doctor looks for the plugin's own name" "$name" "$doctor_name"
hooks_rel="$(jq -r .hooks "$PLUGIN")"
expect_pass "the hooks path is ./-relative, as Claude Code requires" grep -q '^\./' <<<"$hooks_rel"
HOOKS="$REPO_ROOT/${hooks_rel#./}"
expect_pass "the hooks file is there" test -f "$HOOKS"
expect_pass "...and has the top-level hooks wrapper" jq -e '.hooks | type == "object"' "$HOOKS"
# A root SKILL.md would turn the whole plugin into one skill.
expect_fail "no SKILL.md at the plugin root" test -e "$REPO_ROOT/SKILL.md"
expect_pass "the decision-registry skill is where Claude Code looks" \
    test -f "$REPO_ROOT/skills/decision-registry/SKILL.md"
expect_pass "the reg-curate-docs skill is where Claude Code looks" \
    test -f "$REPO_ROOT/skills/reg-curate-docs/SKILL.md"

printf 'the events, as reg setup claude wires them\n'
want_events="$(python3 -c '
import sys; sys.path.insert(0, sys.argv[1])
from reglib import setup
for event, matcher in setup.EVENTS: print(event, matcher or "")' "$REPO_ROOT")"
got_events="$(jq -r '.hooks | to_entries[] | .key as $e | .value[] | "\($e) \(.matcher // "")"' "$HOOKS")"
expect_eq "the same events and matchers" "$want_events" "$got_events"
expect_eq "one handler per event" "1 1" "$(jq -r '[.hooks[] | map(.hooks | length) | add] | map(tostring) | join(" ")' "$HOOKS")"

printf 'the hook, run from the plugin root alone\n'
mkdir -p "$SANDBOX_ROOT/repo/src"
( cd "$SANDBOX_ROOT/repo" && git init -q && python3 "$REG" init >/dev/null \
    && echo x > src/a.py \
    && python3 "$REG" new --kind fallback --title 'A falls back' --affects src/a.py \
         --disposition accepted --reason r --reopen-when w >/dev/null )
payload() {  # payload <event>
    jq -cn --arg e "$1" --arg root "$SANDBOX_ROOT/repo" --arg s "s-$1" '{
        hook_event_name: $e, session_id: $s, cwd: $root, tool_name: "Edit",
        tool_input: {file_path: ($root + "/src/a.py")}, prompt: "look at src/a.py"}'
}
for event in PostToolUse UserPromptSubmit; do
    cmd="$(jq -r --arg e "$event" '.hooks[$e][0].hooks[0].command' "$HOOKS")"
    out="$(cd "$SANDBOX_ROOT/repo" && payload "$event" \
        | env -u REG_BIN PATH=/usr/bin:/bin CLAUDE_PLUGIN_ROOT="$REPO_ROOT" \
              XDG_RUNTIME_DIR="$SANDBOX_ROOT" bash -c "$cmd")"
    expect_pass "$event delivers the record with no reg on PATH" \
        grep -q 'FLBK-0001' <<<"$out"
done

printf 'claude plugin validate\n'
if command -v claude >/dev/null 2>&1; then
    expect_pass "the marketplace validates" claude plugin validate "$REPO_ROOT"
    expect_pass "the plugin validates" claude plugin validate "$PLUGIN"
else
    printf '  skipped: no claude CLI on PATH, so the manifests were checked only structurally\n'
fi

test_summary
