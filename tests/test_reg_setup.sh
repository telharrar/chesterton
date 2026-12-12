#!/usr/bin/env bash
# Description: `reg setup claude` installs the Claude Code hook and the two
# skills from the files reg ships, and wires settings.json (TODO-0488, ADR-0491).
#
# Run from the checkout here; tests/test_reg_wheel.sh runs it again from an
# installed wheel. Every case points CLAUDE_CONFIG_DIR into the sandbox, so the
# real ~/.claude is never read or written.
#
# What is pinned, and why each is silent when it breaks:
#   * the wiring WORKS: a hook command that names a reg or a script that is not
#     there exits 0 and injects nothing, which reads as "no records apply". So
#     the suite runs the wired command and looks for additionalContext.
#   * a re-run changes nothing: a second entry per event answers every edit
#     twice, forever.
#   * a path reg did not link is never replaced without --force, and a refused
#     run writes NOTHING -- a half-applied setup is worse than either outcome.
#   * an unreadable settings.json is refused, never rewritten as {}.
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
# The hook's state and error log, which otherwise land in the user's own.
export XDG_RUNTIME_DIR="$SANDBOX_ROOT/run"; mkdir -m 700 "$XDG_RUNTIME_DIR"
export PYTHONDONTWRITEBYTECODE=1

CFG="$SANDBOX_ROOT/claude"
export CLAUDE_CONFIG_DIR="$CFG"
SETTINGS="$CFG/settings.json"
HOOK="$CFG/reg-hook.sh"
setup() { python3 -B "$REG_CLI" setup claude "$@"; }
commands_for() {  # <event> -> one command per line
    jq -r --arg e "$1" '[.hooks[$e][]? | .hooks[]? | .command] | .[]' "$SETTINGS"
}
WANT_CMD="env REG_BIN='$REG' bash '$HOOK'"

printf 'a fresh setup\n'
out="$(setup 2>&1)"; rc=$?
expect_eq "exits 0" "0" "$rc"
expect_pass "the hook script is a link to the shipped one" \
    test "$(readlink "$HOOK")" = "$REPO_ROOT/integrations/claude/reg-hook.sh"
for s in decision-registry reg-curate-docs; do
    expect_pass "skill $s is a link to the shipped one" \
        test "$(readlink "$CFG/skills/$s")" = "$REPO_ROOT/skills/$s"
done
expect_eq "PostToolUse runs the hook with REG_BIN naming this reg" "$WANT_CMD" "$(commands_for PostToolUse)"
expect_eq "UserPromptSubmit does too" "$WANT_CMD" "$(commands_for UserPromptSubmit)"
expect_eq "PostToolUse is scoped to the file-writing tools" "Edit|Write|NotebookEdit" \
    "$(jq -r '.hooks.PostToolUse[0].matcher' "$SETTINGS")"
expect_eq "with the 30 s timeout" "30" "$(jq -r '.hooks.PostToolUse[0].hooks[0].timeout' "$SETTINGS")"
expect_pass "it says what it did" grep -q 'settings.json' <<<"$out"

# The wiring is only worth anything if the command it wrote delivers records.
REPO="$SANDBOX_ROOT/repo"; mkdir -p "$REPO/src"; : > "$REPO/src/loaders.py"
(cd "$REPO" && git init -q . && python3 -B "$REG_CLI" init >/dev/null 2>&1 \
    && python3 -B "$REG_CLI" new --kind fallback --title "Parser returns empty" \
       --affects 'src/*.py' --disposition accepted --reason "r" --reopen-when "w" >/dev/null 2>&1)
payload="$(printf '{"hook_event_name":"PostToolUse","tool_input":{"file_path":"%s"}}' "$REPO/src/loaders.py")"
out="$(cd "$REPO" && printf '%s' "$payload" | bash -c "$(commands_for PostToolUse)" 2>/dev/null)"
expect_pass "the wired command delivers the record governing an edited file" \
    grep -q 'Parser returns empty' <<<"$out"
expect_pass "and reg doctor sees the hook wired" \
    bash -c "cd '$REPO' && python3 -B '$REG_CLI' doctor 2>&1 | grep -q 'claude-hook: the Claude Code hook is wired'"

printf 'a re-run\n'
cp "$SETTINGS" "$SANDBOX_ROOT/settings.before"
out="$(setup 2>&1)"; rc=$?
expect_eq "exits 0" "0" "$rc"
expect_eq "PostToolUse still has exactly one entry" "1" "$(commands_for PostToolUse | wc -l)"
expect_pass "settings.json is byte-identical" cmp -s "$SETTINGS" "$SANDBOX_ROOT/settings.before"
expect_pass "and it says nothing changed" grep -qi 'unchanged' <<<"$out"

printf 'the same reg, named through another link\n'
# An installer that keeps its own bin directory and a symlinks directory on PATH
# reaches one reg by two paths; the entry names one, the run may be the other.
mkdir -p "$SANDBOX_ROOT/links" && ln -sfn "$REG" "$SANDBOX_ROOT/links/reg"
LINKED="env REG_BIN='$SANDBOX_ROOT/links/reg' bash '$HOOK'"
jq --arg c "$LINKED" '.hooks.UserPromptSubmit[0].hooks[0].command = $c' "$SETTINGS" > "$SETTINGS.tmp" \
    && mv "$SETTINGS.tmp" "$SETTINGS"
cp "$SETTINGS" "$SANDBOX_ROOT/settings.before"
out="$(setup 2>&1)"; rc=$?
expect_eq "is no conflict (exit 0)" "0" "$rc"
expect_pass "and settings.json is left as written" cmp -s "$SETTINGS" "$SANDBOX_ROOT/settings.before"
jq --arg c "$WANT_CMD" '.hooks.UserPromptSubmit[0].hooks[0].command = $c' "$SETTINGS" > "$SETTINGS.tmp" \
    && mv "$SETTINGS.tmp" "$SETTINGS"

printf 'settings that already hold other things\n'
jq '.model = "opus" | .hooks.PostToolUse += [{"matcher": "Edit", "hooks": [{"type": "command", "command": "echo mine"}]}]' \
    "$SETTINGS" > "$SETTINGS.tmp" && mv "$SETTINGS.tmp" "$SETTINGS"
setup >/dev/null 2>&1
expect_eq "an unrelated key survives" "opus" "$(jq -r .model "$SETTINGS")"
expect_pass "an unrelated hook survives" grep -qx 'echo mine' <<<"$(commands_for PostToolUse)"
expect_eq "and reg's entry is still single" "1" "$(commands_for PostToolUse | grep -cF "$WANT_CMD")"

printf 'a link reg made, pointing elsewhere\n'
ln -sfn "$SANDBOX_ROOT/old-checkout/skills/decision-registry" "$CFG/skills/decision-registry"
setup >/dev/null 2>&1
expect_pass "a stale link to another reg's skill is re-pointed" \
    test "$(readlink "$CFG/skills/decision-registry")" = "$REPO_ROOT/skills/decision-registry"

printf 'a hook command written by hand\n'
HAND="env REG_BIN='/opt/other/reg' bash '$HOOK'"
jq --arg c "$HAND" '.hooks.UserPromptSubmit[0].hooks[0].command = $c' "$SETTINGS" > "$SETTINGS.tmp" \
    && mv "$SETTINGS.tmp" "$SETTINGS"
out="$(setup 2>&1)"; rc=$?
expect_eq "is reported as a conflict (exit 1)" "1" "$rc"
expect_eq "and left exactly as written" "$HAND" "$(commands_for UserPromptSubmit)"
expect_pass "naming it" grep -qF '/opt/other/reg' <<<"$out"
setup --force >/dev/null 2>&1
expect_eq "--force rewrites it in place" "$WANT_CMD" "$(commands_for UserPromptSubmit)"
expect_eq "without adding a second entry" "1" "$(commands_for UserPromptSubmit | wc -l)"

printf 'a real file where the hook goes\n'
rm -f "$HOOK"; printf '#!/bin/sh\n# mine\n' > "$HOOK"
rm -f "$CFG/skills/reg-curate-docs"
jq 'del(.hooks)' "$SETTINGS" > "$SETTINGS.tmp" && mv "$SETTINGS.tmp" "$SETTINGS"
out="$(setup 2>&1)"; rc=$?
expect_eq "is refused (exit 1)" "1" "$rc"
expect_pass "and left alone" grep -q '# mine' "$HOOK"
expect_pass "naming it" grep -qF "$HOOK" <<<"$out"
expect_pass "and NOTHING else was written: the missing skill stays missing" \
    test ! -e "$CFG/skills/reg-curate-docs"
expect_eq "nor were the hooks wired" "" "$(commands_for PostToolUse)"
setup --force >/dev/null 2>&1
expect_pass "--force replaces it with the link" \
    test "$(readlink "$HOOK")" = "$REPO_ROOT/integrations/claude/reg-hook.sh"

printf 'an unreadable settings.json\n'
printf '{ "hooks": ' > "$SETTINGS"
out="$(setup 2>&1)"; rc=$?
expect_eq "is refused (exit 1)" "1" "$rc"
expect_eq "and never rewritten" '{ "hooks": ' "$(cat "$SETTINGS")"
out="$(setup --force 2>&1)"; rc=$?
expect_eq "not even with --force" '{ "hooks": ' "$(cat "$SETTINGS")"

printf -- '--dry-run\n'
DRY="$SANDBOX_ROOT/dry"
out="$(CLAUDE_CONFIG_DIR="$DRY" python3 -B "$REG_CLI" setup claude --dry-run 2>&1)"; rc=$?
expect_eq "exits 0" "0" "$rc"
expect_pass "writes nothing" test ! -e "$DRY"
expect_pass "but says what it would do" grep -qF "$DRY/reg-hook.sh" <<<"$out"

# --mod (ADR-0516): opt-in, and once there kept by every later run, because the
# run that follows an upgrade does not pass the flag and must re-point the link.
printf -- '--mod\n'
MCFG="$SANDBOX_ROOT/modcfg"; MSET="$MCFG/settings.json"; MOD="$MCFG/reg-hover"
mod_setup() { CLAUDE_CONFIG_DIR="$MCFG" python3 -B "$REG_CLI" setup claude "$@"; }
plugin_dirs() { jq -r '.env.CLAUDE_CODE_PLUGIN_DIRS // empty' "$MSET"; }
mkdir -p "$MCFG"; printf '{"env": {"CLAUDE_CODE_PLUGIN_DIRS": "/mine/plugin", "FOO": "1"}}\n' > "$MSET"
mod_setup >/dev/null 2>&1
expect_pass "is not set up without the flag" test ! -e "$MOD"
expect_eq "nor listed" "/mine/plugin" "$(plugin_dirs)"
out="$(mod_setup --mod 2>&1)"; rc=$?
expect_eq "exits 0" "0" "$rc"
expect_pass "links the shipped mod" \
    test "$(readlink "$MOD")" = "$REPO_ROOT/integrations/claude/reg-hover"
expect_eq "lists it after the folders already there" "/mine/plugin:$MOD" "$(plugin_dirs)"
expect_eq "and leaves the rest of env alone" "1" "$(jq -r .env.FOO "$MSET")"
expect_pass "it says so" grep -q 'listed' <<<"$out"
cp "$MSET" "$SANDBOX_ROOT/modset.before"
ln -sfn "$SANDBOX_ROOT/old-install/integrations/claude/reg-hover" "$MOD"
out="$(mod_setup 2>&1)"; rc=$?
expect_eq "a later run without the flag exits 0" "0" "$rc"
expect_pass "and re-points the link into this install" \
    test "$(readlink "$MOD")" = "$REPO_ROOT/integrations/claude/reg-hover"
expect_pass "with settings.json byte-identical" cmp -s "$MSET" "$SANDBOX_ROOT/modset.before"
rm -f "$MOD"; mkdir "$MOD"
out="$(mod_setup --mod 2>&1)"; rc=$?
expect_eq "a real directory where the mod goes is a conflict (exit 1)" "1" "$rc"
expect_pass "left alone" test -d "$MOD" -a ! -L "$MOD"
printf '{"env": {"CLAUDE_CODE_PLUGIN_DIRS": ["/a"]}}\n' > "$MSET"; rmdir "$MOD"
out="$(mod_setup --mod --force 2>&1)"; rc=$?
expect_eq "a list that is not a string is refused even with --force" "1" "$rc"
expect_eq "and never rewritten" '["/a"]' "$(jq -c .env.CLAUDE_CODE_PLUGIN_DIRS "$MSET")"
printf '{"env": {"CLAUDE_CODE_PLUGIN_DIRS": []}}\n' > "$MSET"
out="$(mod_setup --mod --force 2>&1)"; rc=$?
expect_eq "an empty list is no string either: refused (exit 1)" "1" "$rc"
expect_eq "and never rewritten" '[]' "$(jq -c .env.CLAUDE_CODE_PLUGIN_DIRS "$MSET")"

# Turned off by hand, by either half: the entry or the link.
printf '{"env": {"CLAUDE_CODE_PLUGIN_DIRS": "/mine/plugin"}}\n' > "$MSET"
mod_setup --mod >/dev/null 2>&1
jq '.env.CLAUDE_CODE_PLUGIN_DIRS = "/mine/plugin"' "$MSET" > "$MSET.tmp" && mv "$MSET.tmp" "$MSET"
mod_setup >/dev/null 2>&1
expect_eq "an entry removed by hand is not brought back" "/mine/plugin" "$(plugin_dirs)"
mod_setup --mod >/dev/null 2>&1
rm "$MOD"
out="$(mod_setup 2>&1)"; rc=$?
expect_eq "with the link removed by hand, a run exits 0" "0" "$rc"
expect_eq "and drops the entry that pointed at it, keeping the rest" "/mine/plugin" "$(plugin_dirs)"
expect_pass "it says so" grep -q 'unlisted' <<<"$out"
expect_pass "and does not bring the link back" test ! -e "$MOD"
printf '{"env": {"CLAUDE_CODE_PLUGIN_DIRS": "%s"}}\n' "$MOD" > "$MSET"
mod_setup >/dev/null 2>&1
expect_eq "an entry that was the only one goes with its key" "null" "$(jq -c .env.CLAUDE_CODE_PLUGIN_DIRS "$MSET")"

FCFG="$SANDBOX_ROOT/modfresh"
out="$(CLAUDE_CONFIG_DIR="$FCFG" python3 -B "$REG_CLI" setup claude --mod 2>&1)"
expect_pass "settings.json wired and listed in one run counts as one change: 4 links and it" \
    grep -q '5 change(s)' <<<"$out"

printf 'outside any repository\n'
expect_pass "needs no .reg/config" \
    bash -c "cd '$SANDBOX_ROOT' && CLAUDE_CONFIG_DIR='$SANDBOX_ROOT/norepo' python3 -B '$REG_CLI' setup claude >/dev/null 2>&1"

# `reg setup skills DIR...` (ADR-0501): the two skills into any directory, by
# the same rules, and nothing else.
skills() { python3 -B "$REG_CLI" setup skills "$@"; }
SK="$SANDBOX_ROOT/skilldirs"
OC="$SK/opencode/skills"; CX="$SK/agents/skills"

printf 'reg setup skills, fresh\n'
out="$(CLAUDE_CONFIG_DIR="$SK/claude-untouched" skills "$OC" "$CX" 2>&1)"; rc=$?
expect_eq "exits 0" "0" "$rc"
for d in "$OC" "$CX"; do
    for s in decision-registry reg-curate-docs; do
        expect_pass "${d#"$SK"/}: $s is a link to the shipped skill" \
            test "$(readlink "$d/$s")" = "$REPO_ROOT/skills/$s"
    done
done
expect_pass "it creates a skills directory that did not exist" test -d "$OC"
expect_pass "it touches nothing of Claude's: no config dir, no hook, no settings" \
    test ! -e "$SK/claude-untouched"
expect_pass "it says what it did, per path" grep -qF "$CX/reg-curate-docs" <<<"$out"

printf 'reg setup skills, re-run\n'
out="$(skills "$OC" "$CX" 2>&1)"; rc=$?
expect_eq "exits 0" "0" "$rc"
expect_pass "and says nothing changed" grep -qi 'unchanged' <<<"$out"
expect_fail "and reports no change" grep -qiE '^ *(linked|relinked|replaced) ' <<<"$out"

printf 'reg setup skills, over a deployer'"'"'s link\n'
# A machine-setup deployer links each skill to its own tree,
# whose path also ends in skills/<name>: reg's, by ADR-0491's test.
mkdir -p "$SK/assets/skills/decision-registry"
ln -sfn "$SK/assets/skills/decision-registry" "$OC/decision-registry"
out="$(skills "$OC" 2>&1)"; rc=$?
expect_eq "exits 0, no --force needed" "0" "$rc"
expect_pass "the link is re-pointed at the shipped skill" \
    test "$(readlink "$OC/decision-registry")" = "$REPO_ROOT/skills/decision-registry"

printf 'reg setup skills, refused\n'
ln -sfn "$SK/elsewhere/thing" "$CX/decision-registry"
mkdir -p "$SK/fresh"
rm -f "$OC/reg-curate-docs"
out="$(skills "$OC" "$CX" "$SK/fresh" 2>&1)"; rc=$?
expect_eq "a link that is not reg's is a conflict (exit 1)" "1" "$rc"
expect_eq "and left as it was" "$SK/elsewhere/thing" "$(readlink "$CX/decision-registry")"
expect_pass "naming it" grep -qF "$CX/decision-registry" <<<"$out"
expect_pass "and NOTHING is written in any directory: the missing link stays missing" \
    test ! -e "$OC/reg-curate-docs"
expect_pass "... nor is a later directory filled" test ! -e "$SK/fresh/decision-registry"
rm -f "$CX/reg-curate-docs"; mkdir -p "$CX/reg-curate-docs"; : > "$CX/reg-curate-docs/mine.md"
out="$(skills "$CX" 2>&1)"; rc=$?
expect_eq "a real directory in the way is refused (exit 1)" "1" "$rc"
expect_pass "and kept" test -f "$CX/reg-curate-docs/mine.md"
out="$(skills --force "$OC" "$CX" 2>&1)"; rc=$?
expect_eq "--force resolves both" "0" "$rc"
expect_pass "--force moved the real directory aside, never deleted it" \
    bash -c 'ls -d "$1"/reg-curate-docs.reg-replaced-* >/dev/null 2>&1 && test -f "$(ls -d "$1"/reg-curate-docs.reg-replaced-* | head -n 1)/mine.md"' _ "$CX"
expect_pass "... and linked the skill" \
    test "$(readlink "$CX/reg-curate-docs")" = "$REPO_ROOT/skills/reg-curate-docs"
expect_pass "... and re-pointed the foreign link" \
    test "$(readlink "$CX/decision-registry")" = "$REPO_ROOT/skills/decision-registry"

printf 'reg setup skills, a DIR that is a file\n'
: > "$SK/afile"
out="$(skills --force "$SK/afile" "$SK/ok" 2>&1)"; rc=$?
expect_eq "is refused, even with --force (exit 1)" "1" "$rc"
expect_pass "naming it" grep -qF "$SK/afile" <<<"$out"
expect_pass "and nothing is written for the other DIR" test ! -e "$SK/ok"

printf 'reg setup skills, the edges\n'
out="$(skills --dry-run "$SK/dry" 2>&1)"; rc=$?
expect_eq "--dry-run exits 0" "0" "$rc"
expect_pass "--dry-run writes nothing" test ! -e "$SK/dry"
expect_pass "--dry-run says what it would do" grep -qF "$SK/dry/decision-registry" <<<"$out"
out="$(python3 -B "$REG_CLI" setup skills 2>&1)"; rc=$?
expect_eq "no DIR is a usage error" "2" "$rc"
out="$(cd "$SK" && skills rel/skills 2>&1)"; rc=$?
expect_pass "a relative DIR is taken from the working directory" \
    test "$(readlink "$SK/rel/skills/decision-registry")" = "$REPO_ROOT/skills/decision-registry"
out="$(skills "$SK/twice" "$SK/twice/" 2>&1)"; rc=$?
expect_eq "one DIR named twice is linked once" "0" "$rc"
expect_eq "... and planned once" "1" "$(grep -cF "$SK/twice/decision-registry" <<<"$out")"
expect_pass "needs no repository" \
    bash -c "cd '$SANDBOX_ROOT' && python3 -B '$REG_CLI' setup skills '$SK/norepo' >/dev/null 2>&1"

# `reg setup codex` (ADR-0504): the hook script and Codex's hooks.json, by the
# same rules. Codex's file edits arrive as apply_patch, whose payload names its
# files only inside the patch (TODO-0503).
CODEX="$SANDBOX_ROOT/codex"
CHOOKS="$CODEX/hooks.json"
csetup() { CODEX_HOME="$CODEX" python3 -B "$REG_CLI" setup codex "$@"; }
ccommands_for() {  # <event> -> one command per line
    jq -r --arg e "$1" '[.hooks[$e][]? | .hooks[]? | .command] | .[]' "$CHOOKS"
}
CWANT="env REG_BIN='$REG' bash '$CODEX/reg-hook.sh'"

printf 'reg setup codex, beside a hook already there\n'
mkdir -p "$CODEX"
printf '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"bash notify.sh session"}]}]}}\n' \
    > "$CHOOKS"
out="$(csetup 2>&1)"; rc=$?
expect_eq "exits 0" "0" "$rc"
expect_pass "the hook script is a link to the shipped one" \
    test "$(readlink "$CODEX/reg-hook.sh")" = "$REPO_ROOT/integrations/claude/reg-hook.sh"
expect_eq "PostToolUse runs it, with REG_BIN naming this reg" "$CWANT" "$(ccommands_for PostToolUse)"
expect_eq "... on apply_patch, Codex's file-edit tool" '^apply_patch$' \
    "$(jq -r '.hooks.PostToolUse[0].matcher' "$CHOOKS")"
expect_eq "UserPromptSubmit runs it too" "$CWANT" "$(ccommands_for UserPromptSubmit)"
expect_eq "with the 30 s timeout" "30" "$(jq -r '.hooks.UserPromptSubmit[0].hooks[0].timeout' "$CHOOKS")"
expect_eq "the hook already there survives" "bash notify.sh session" "$(ccommands_for SessionStart)"
expect_pass "no skills are linked under Codex's config dir" test ! -e "$CODEX/skills"
expect_pass "it says Codex runs the hook only once trusted in /hooks" grep -q 'approve it in /hooks' <<<"$out"

printf 'reg setup codex, re-run\n'
cp "$CHOOKS" "$SANDBOX_ROOT/hooks.before"
out="$(csetup 2>&1)"; rc=$?
expect_eq "exits 0" "0" "$rc"
expect_pass "hooks.json is byte-identical" cmp -s "$CHOOKS" "$SANDBOX_ROOT/hooks.before"
expect_fail "and asks for no trust, since nothing it runs changed" grep -q 'approve it in /hooks' <<<"$out"

printf 'reg setup codex, the edges\n'
HAND="env REG_BIN='/opt/other/reg' bash '$CODEX/reg-hook.sh'"
jq --arg c "$HAND" '.hooks.UserPromptSubmit[0].hooks[0].command = $c' "$CHOOKS" > "$CHOOKS.tmp" \
    && mv "$CHOOKS.tmp" "$CHOOKS"
out="$(csetup 2>&1)"; rc=$?
expect_eq "a hand-written reg hook command is a conflict (exit 1)" "1" "$rc"
expect_eq "... left as written" "$HAND" "$(ccommands_for UserPromptSubmit)"
csetup --force >/dev/null 2>&1
expect_eq "--force rewrites it in place" "$CWANT" "$(ccommands_for UserPromptSubmit)"
out="$(CODEX_HOME="$CODEX" python3 -B "$REG_CLI" setup codex --config-dir "$SANDBOX_ROOT/codex2" 2>&1)"
expect_pass "--config-dir wins over CODEX_HOME" test -L "$SANDBOX_ROOT/codex2/reg-hook.sh"
out="$(CODEX_HOME="$SANDBOX_ROOT/codexdry" python3 -B "$REG_CLI" setup codex --dry-run 2>&1)"; rc=$?
expect_eq "--dry-run exits 0" "0" "$rc"
expect_pass "--dry-run writes nothing" test ! -e "$SANDBOX_ROOT/codexdry"

# The wired command, fed the payload shapes Codex 0.159.2 sends. Each gets its
# own session, or the hook's per-session dedup answers "unchanged".
codex_hook() {  # <session> <tool> <patch-or-command> -> what the wired hook prints
    jq -n --arg s "$1" --arg t "$2" --arg c "$3" \
        '{hook_event_name: "PostToolUse", session_id: $s, tool_name: $t, tool_input: {command: $c}}' \
        | (cd "$REPO" && bash -c "$(ccommands_for PostToolUse)" 2>/dev/null)
}
printf 'a Codex apply_patch payload\n'
out="$(codex_hook cx1 apply_patch $'*** Begin Patch\n*** Update File: '"$REPO"$'/src/loaders.py\n@@\n x = 1\n+y = 2\n*** End Patch')"
expect_pass "an updated file's record is delivered" grep -q 'Parser returns empty' <<<"$out"
printf 'z = 1\n' > "$REPO/src/fresh.py"
out="$(codex_hook cx2 apply_patch $'*** Begin Patch\n*** Add File: src/fresh.py\n+z = 1\n*** End Patch')"
expect_pass "so is an added file's, named relative to the repository" grep -q 'Parser returns empty' <<<"$out"
printf 'notes\n' > "$REPO/notes.txt"
out="$(codex_hook cx3 apply_patch $'*** Begin Patch\n*** Update File: notes.txt\n*** Move to: src/moved.py\n@@\n-notes\n+m = 1\n*** End Patch')"
expect_pass "and a moved file's, by its new name" grep -q 'Parser returns empty' <<<"$out"
out="$(codex_hook cx4 Bash $'cat <<EOF\n*** Update File: src/loaders.py\nEOF')"
expect_eq "a shell command that merely contains a patch header is not a patch" "" "$out"

test_summary
