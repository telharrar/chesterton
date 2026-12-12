#!/usr/bin/env bash
# Description: The reg CLI, continued from tests/test_reg_records.sh: lint at
# scale, the pre-commit wrappers, the hook, markers in prose, numbering, the
# record walk, what the blocking rules check, a configured directory's one
# spelling, and a write that cannot finish.
#
# One suite split in three so the parallel runner is not left waiting on it;
# the setup is shared through tests/_records_lib.sh.
set -uo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
# shellcheck source=./_records_lib.sh
source "$TEST_DIR/_records_lib.sh"

printf '\n=== lint stays linear in the tree ===\n'
# `lint` asks every record's globs about every file. Deriving the tree listing
# per glob is quadratic in a way that is invisible at the call site -- it looks
# like one function call -- and it cost 4.3s on 74 records, which is the
# difference between a pre-commit hook and one nobody enables. A wall-clock
# bound is a blunt instrument, but the failure it guards is order-of-magnitude:
# the quadratic form needs minutes on the repo built below.
REPO="$(new_repo)"
mkdir -p "$REPO/src"
for i in $(seq 1 150); do : > "$REPO/src/mod_$i.py"; done
for i in $(seq 1 40); do
    reg_line --root "$REPO" new --kind assumption --title "Scaling record $i" \
        --disposition guarded --affects "src/mod_$i.py"
done | reg_batch >/dev/null
t0=$(date +%s)
(cd "$REPO" && python3 -B "$REG_CLI" lint >/dev/null 2>&1) || true
t1=$(date +%s)
expect_pass "lint over 40 records x 150 files finishes well under 20s" \
    bash -c "test \$(( $t1 - $t0 )) -lt 20"
expect_pass "and it still reports correctly at that size" \
    bash -c "(cd '$REPO' && python3 -B '$REG_CLI' lint 2>&1) | grep -q '40 record'"

printf '\n=== the pre-commit wrappers ===\n'
# These are what pre-commit actually invokes, so their guards matter as much as
# the CLI's. Both must no-op in a repo that has never run `reg init`: `reg` is
# opt-in per project, and a hook that fails an unrelated checkout is a hook that
# gets uninstalled.
LINT_HOOK="$REPO_ROOT/hooks/pre-commit-reg-lint.sh"
SCAN_HOOK="$REPO_ROOT/hooks/pre-commit-reg-scan.sh"

BARE="$(mktemp -d "$SANDBOX_ROOT/bare.XXXXXX")"
(cd "$BARE" && bash "$LINT_HOOK" >/dev/null 2>&1)
expect_eq "reg_lint no-ops in a repo with no .reg/config" "0" "$?"
(cd "$BARE" && bash "$SCAN_HOOK" some_file.py >/dev/null 2>&1)
expect_eq "reg_scan no-ops in a repo with no .reg/config" "0" "$?"

GATE="$(new_repo)"
mkdir -p "$GATE/src" && : > "$GATE/src/a.py"
mk "$GATE" decision "A real decision" accepted --affects 'src/a.py' >/dev/null
(cd "$GATE" && bash "$LINT_HOOK" >/dev/null 2>&1)
expect_eq "reg_lint passes on a clean registry" "0" "$?"

# The gate must BLOCK on a Class 1 failure -- that is the whole difference
# between the two classes, and a gate that cannot fail is decoration.
cat > "$GATE/docs/registry/ASMP-0001-collide.md" <<'YAML'
---
id: ASMP-0001
kind: assumption
title: A hand-picked number that collides
disposition: guarded
affects:
  - src/a.py
created: 2026-08-27
---

Body.
YAML
(cd "$GATE" && bash "$LINT_HOOK" >/dev/null 2>&1)
expect_eq "reg_lint BLOCKS on a duplicate id" "1" "$?"

# The advisory pass must survive the same broken registry: it reports on code,
# and refusing to run because the records are mid-edit would make it a gate.
(cd "$GATE" && bash "$SCAN_HOOK" src/a.py >/dev/null 2>&1)
expect_eq "reg_scan still exits 0 while the registry is broken" "0" "$?"
rm -f "$GATE/docs/registry/ASMP-0001-collide.md"
(cd "$GATE" && bash "$LINT_HOOK" >/dev/null 2>&1)
expect_eq "reg_lint passes again once the collision is removed" "0" "$?"

# Neither wrapper may leave bytecode in the tree it is checking.
(cd "$GATE" && bash "$LINT_HOOK" >/dev/null 2>&1)
expect_eq "the wrappers leave no __pycache__ behind" "0" \
    "$(find "$GATE" -name '__pycache__' | wc -l)"

# --- the hooks with no CLI beside them -----------------------------------
# NOT the pre-commit-consumer case: pre-commit clones the WHOLE repository at
# the pinned `rev`, so a consuming repo has reg.py beside the hooks and the
# sibling answers there (which is the point of preferring it -- see the
# precedence assertions below). The sibling is absent when these scripts are
# lifted OUT of the checkout: vendored, hand-copied, wired by absolute path.
# That is the case here, and then $REG_BIN or PATH has to answer.
#
# Copied ALONE into a scratch tree for exactly that reason: run in place the
# hook would find the checkout's reg.py through its own dirname, and every assertion
# below would pass while testing nothing.
LONE="$(mktemp -d "$SANDBOX_ROOT/lone.XXXXXX")"
LONE_REPO="$(new_repo)"
mkdir -p "$LONE/hooks" "$LONE/nobin"
cp "$LINT_HOOK" "$LONE/hooks/pre-commit-reg-lint.sh"
cp "$SCAN_HOOK" "$LONE/hooks/pre-commit-reg-scan.sh"
# A PATH holding exactly what the hook needs and NOT `reg`. Without the three
# the hook would die at 127 for reasons unrelated to the property under test --
# `env PATH=... bash` resolves bash through the NEW PATH, and the resolver calls
# dirname.
for _b in bash dirname python3; do ln -s "$(command -v "$_b")" "$LONE/nobin/$_b"; done

out="$(cd "$LONE_REPO" && env -u REG_BIN PATH="$LONE/nobin" \
       bash "$LONE/hooks/pre-commit-reg-lint.sh" 2>&1)" && rc=0 || rc=$?
# EXIT 1, not 0. A blocking gate that cannot run must block: the repo carries
# a .reg/config, so it has asked for the gate, and a green "skipping" line is
# indistinguishable from a clean run -- a gate that can report pass forever
# against a CLI that was never there.
expect_eq "the lint hook with no CLI anywhere BLOCKS" "1" "$rc"
expect_pass "and says what to set" \
    bash -c "printf '%s' \"\$1\" | grep -q 'REG_BIN'" _ "$out"

(cd "$LONE_REPO" && env PATH="$LONE/nobin" REG_BIN="$REG" \
    bash "$LONE/hooks/pre-commit-reg-lint.sh" >/dev/null 2>&1)
expect_eq "the same hook runs once REG_BIN names the CLI" "0" "$?"

# The advisory half is the other way round, and deliberately: a pass that fails
# the commit because it could not run is a blocking pass with extra steps.
(cd "$LONE_REPO" && env -u REG_BIN PATH="$LONE/nobin" \
    bash "$LONE/hooks/pre-commit-reg-scan.sh" src/loaders.py >/dev/null 2>&1)
expect_eq "the scan hook with no CLI anywhere still exits 0" "0" "$?"

# PRECEDENCE: the CLI beside the hook beats one on PATH. The hook and the reg.py
# in its parent directory ship together -- in pre-commit's clone and in a checkout
# of reg itself -- while a `reg` on PATH is some other installation of some other
# vintage. With PATH first, this repository's own blocking gate linted with the
# INSTALLED reg while the commit being gated was changing the CLI, and reported
# two errors against records the checkout's reg accepts. Two stubs with distinct
# exit codes, because "it ran" is not the property -- WHICH ONE ran is.
printf 'import sys; sys.exit(7)\n'                      > "$LONE/reg.py"
printf '#!/usr/bin/env python3\nimport sys; sys.exit(9)\n' > "$LONE/nobin/reg"
chmod +x "$LONE/nobin/reg"
(cd "$LONE_REPO" && env -u REG_BIN PATH="$LONE/nobin" \
    bash "$LONE/hooks/pre-commit-reg-lint.sh" >/dev/null 2>&1)
expect_eq "the sibling reg.py wins over a reg on PATH" "7" "$?"
(cd "$LONE_REPO" && env PATH="$LONE/nobin" REG_BIN="$REG" \
    bash "$LONE/hooks/pre-commit-reg-lint.sh" >/dev/null 2>&1)
expect_eq "and REG_BIN still outranks both" "0" "$?"

# A SET-BUT-NONEXISTENT REG_BIN. Both stubs are in place above, so a
# fall-through has somewhere to go -- which is precisely the failure: the
# resolver tests `-f "$REG_BIN"` and, when it does not hold, hands the gate the
# sibling instead, silently. The commit is then gated by the CLI the operator
# explicitly asked it NOT to use, and pre-commit prints green. An explicit
# override that cannot be honoured is a fault, not a fallback.
LONE_MISSING="$LONE/moved-away/reg.py"
out="$(cd "$LONE_REPO" && env PATH="$LONE/nobin" REG_BIN="$LONE_MISSING" \
       bash "$LONE/hooks/pre-commit-reg-lint.sh" 2>&1)" && rc=0 || rc=$?
# 1, not 7: exit 7 would BE the silent fall-through to the sibling stub.
expect_eq "the lint hook BLOCKS on a REG_BIN that is not a file" "1" "$rc"
expect_pass "and names the path it was told to use" \
    bash -c 'printf "%s" "$1" | grep -qF "$2"' _ "$out" "$LONE_MISSING"

# The advisory half keeps its exit-0 contract -- a pass that fails the commit
# because it could not run is a blocking pass with extra steps -- so here the
# fall-through is right and only the SILENCE was wrong. One line on stderr,
# naming both halves: what was ignored, and what ran instead.
err="$(cd "$LONE_REPO" && env PATH="$LONE/nobin" REG_BIN="$LONE_MISSING" \
       bash "$LONE/hooks/pre-commit-reg-scan.sh" src/loaders.py 2>&1 >/dev/null)" \
       && rc=0 || rc=$?
expect_eq "the scan hook with a missing REG_BIN still exits 0" "0" "$rc"
expect_pass "but says on stderr which path it ignored" \
    bash -c 'printf "%s" "$1" | grep -qF "$2"' _ "$err" "$LONE_MISSING"
expect_pass "and which CLI it fell back to" \
    bash -c 'printf "%s" "$1" | grep -qF "$2"' _ "$err" "$LONE/reg.py"

# A `reg` that is NOT a Python file -- a pipx console script, a shell wrapper --
# is a program, and the hooks used to hand every resolved CLI to `python3 -B`,
# which parses a shell script as Python and fails with a SyntaxError the gate
# reports as a registry failure (TODO-0439). A `.py` still goes through
# python3 -B; anything else is executed. The stub is a bash script that records
# its arguments, so "python3 read it" (SyntaxError, exit 1, no record) and "it
# ran" (the record) cannot be confused.
rm -f "$LONE/reg.py"
WRAP_LOG="$LONE/wrapper.log"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> %q\nexit 0\n' "$WRAP_LOG" > "$LONE/nobin/reg"
chmod +x "$LONE/nobin/reg"
: > "$WRAP_LOG"
(cd "$LONE_REPO" && env -u REG_BIN PATH="$LONE/nobin" \
    bash "$LONE/hooks/pre-commit-reg-lint.sh" >/dev/null 2>&1)
expect_eq "the lint hook runs a shell-wrapper reg found on PATH" "0" "$?"
expect_pass "...executing it, not feeding it to python3" \
    grep -q '^lint --summary-warnings$' "$WRAP_LOG"
expect_pass "...for both of its calls" grep -q '^render --check$' "$WRAP_LOG"
: > "$WRAP_LOG"
(cd "$LONE_REPO" && env -u REG_BIN PATH="$LONE/nobin" \
    bash "$LONE/hooks/pre-commit-reg-scan.sh" src/loaders.py >/dev/null 2>&1)
expect_pass "the scan hook executes it too" grep -q '^scan -q' "$WRAP_LOG"
# REG_BIN naming a wrapper is the same case, reached explicitly.
cp "$LONE/nobin/reg" "$LONE/reg-wrapper"
rm -f "$LONE/nobin/reg"
: > "$WRAP_LOG"
(cd "$LONE_REPO" && env PATH="$LONE/nobin" REG_BIN="$LONE/reg-wrapper" \
    bash "$LONE/hooks/pre-commit-reg-lint.sh" >/dev/null 2>&1)
expect_eq "a REG_BIN naming a wrapper script is executed" "0" "$?"
expect_pass "...and received the lint call" grep -q '^lint --summary-warnings$' "$WRAP_LOG"

# A merge commit runs pre-merge-commit, not pre-commit, and a push runs
# pre-push. Six duplicate ids reached main on 2026-09-12 through exactly
# that gap. The consumer-facing hook and this repo's own wiring must both
# name all three stages.
reg_lint_stages() {  # reg_lint_stages <yaml> -> the stages: line of the reg-lint entry
    awk '/id: reg-lint/{f=1} f && /stages:/{print; exit}' "$1"
}
export -f reg_lint_stages
for y in "$REPO_ROOT/.pre-commit-config.yaml" "$REPO_ROOT/.pre-commit-hooks.yaml"; do
    for stage in pre-commit pre-merge-commit pre-push; do
        expect_pass "reg-lint runs at $stage in ${y##*/}" \
            bash -c "reg_lint_stages '$y' | grep -q '$stage'"
    done
done
# And the stage has to be INSTALLED, not just declared. `default_install_hook_types`
# is what a bare `pre-commit install` -- the path AGENTS.md and 00_initialize.sh's
# own fallback advice both document -- actually writes into .git/hooks. Declaring
# the stage without it yields a blocking gate that nothing invokes and that says
# nothing about being skipped.
expect_pass "default_install_hook_types names pre-merge-commit" \
    grep -q '^default_install_hook_types:.*pre-merge-commit' \
    "$REPO_ROOT/.pre-commit-config.yaml"

# render --check runs inside the gate: a stale rendered file is a lie about a
# record, and regenerating is deterministic, so blocking has no false positive.
PCR="$SANDBOX_ROOT/pcrender"; mkdir -p "$PCR/src"; printf 'q = 1\n' > "$PCR/src/q.py"
python3 -B "$REG_CLI" --root "$PCR" init >/dev/null 2>&1
python3 -B "$REG_CLI" --root "$PCR" new --kind decision --title 'rendered one' \
    --disposition accepted --affects 'src/q.py' >/dev/null 2>&1
printf 'render_targets:\n  - cursor\n' >> "$PCR/.reg/config"
(cd "$PCR" && bash "$LINT_HOOK" >/dev/null 2>&1)
expect_eq "the gate fails while render output is missing" "1" "$?"
python3 -B "$REG_CLI" --root "$PCR" render >/dev/null
(cd "$PCR" && bash "$LINT_HOOK" >/dev/null 2>&1)
expect_eq "the gate passes once rendered" "0" "$?"
expect_pass "reg-render-tests is wired locally" \
    grep -q 'entry: tests/test_reg_render.sh' "$REPO_ROOT/.pre-commit-config.yaml"

printf '\n=== the hook: loud when it matters, silent otherwise ===\n'
# Silence is the common case and must cost nothing, and EVERY failure path must
# be silent + exit 0: a registry that breaks an edit because its own hook threw
# is worse than one that says nothing.
WRAP="$REPO_ROOT/integrations/claude/reg-hook.sh"
REPO="$(new_repo)"
mk "$REPO" fallback "Parser returns empty" accepted --affects 'src/*.py' \
    --reason "absent evidence is not evidence of absence" \
    --reopen-when "grep -q raise src/loaders.py" >/dev/null

hook() {  # hook <json>  -> stdout of `reg hook`, run from inside the repo
    printf '%s' "$1" | (cd "$REPO" && python3 -B "$REG_CLI" hook 2>/dev/null)
}
post_json() { printf '{"hook_event_name":"PostToolUse","tool_input":{"file_path":"%s"}}' "$1"; }

out="$(hook "$(post_json "$REPO/src/loaders.py")")"
expect_pass "a touched file with records yields additionalContext" \
    bash -c "printf '%s' \"\$1\" | grep -q additionalContext" _ "$out"
expect_pass "the payload is well-formed JSON" \
    bash -c "printf '%s' \"\$1\" | python3 -c 'import json,sys; json.load(sys.stdin)'" _ "$out"
expect_pass "the hook echoes the event name back" \
    bash -c "printf '%s' \"\$1\" | grep -q PostToolUse" _ "$out"

out="$(hook "$(post_json "$REPO/.reg/config")")"
expect_eq "a file with no records emits nothing at all" "" "$out"

# --- the budget is enforced on the shape that actually occurs -----------------
# A PostToolUse payload names ONE file, so the truncation guard must not depend
# on a *previous* block existing. It did, which made hook_budget unenforceable
# for every edit while still looking correct on a multi-file prompt. A cap that
# only works in the rare shape is not a cap.
for i in 1 2 3 4 5 6; do
    mk "$REPO" assumption "Budget filler number $i" guarded --affects 'src/*.py' >/dev/null
done
out="$(printf '%s' "$(post_json "$REPO/src/loaders.py")" \
       | (cd "$REPO" && python3 -B "$REG_CLI" hook --budget 200 2>/dev/null))"
expect_pass "a tight budget truncates a single-file payload" \
    bash -c "test \"\$(printf '%s' \"\$1\" | wc -c)\" -lt 900" _ "$out"
expect_pass "truncation says so, and says how to see the rest" \
    bash -c "printf '%s' \"\$1\" | grep -q 'more, NOT detailed'" _ "$out"
expect_pass "and it names the command that reads the withheld ones" \
    bash -c "printf '%s' \"\$1\" | grep -q 'read any with: reg query --file'" _ "$out"
# TRUNCATION MAY HIDE DETAIL. IT MAY NOT HIDE EXISTENCE.
# A bare "4 more" says something exists without saying what, which a reader
# cannot distinguish from nothing existing -- and a reader who cannot see that a
# record EXISTS will confidently assert the opposite of what it says. Not a
# hypothesis: a `done` record sat 7th of 7 on the second file of a two-file
# payload, was never rendered, and the agent editing that very file reported the
# work as still outstanding. An id plus a disposition is ~22 characters and is
# the whole of what retrieval owes once it has run out of room.
expect_pass "every withheld record is still NAMED, with its disposition" \
    bash -c "printf '%s' \"\$1\" | grep -qE '(ASMP|FLBK)-[0-9]{4}\[[a-z-]+\]'" _ "$out"
expect_pass "a tight budget still yields at least one record" \
    bash -c "printf '%s' \"\$1\" | grep -qE 'ASMP-|FLBK-'" _ "$out"
out="$(printf '%s' "$(post_json "$REPO/src/loaders.py")" \
       | (cd "$REPO" && python3 -B "$REG_CLI" hook --budget 99999 2>/dev/null))"
expect_pass "a generous budget does not truncate" \
    bash -c "! printf '%s' \"\$1\" | grep -q 'more, NOT detailed'" _ "$out"

out="$(hook '{"hook_event_name":"UserPromptSubmit","prompt":"please refactor src/loaders.py"}')"
expect_pass "UserPromptSubmit surfaces records for a file named in the prompt" \
    bash -c "printf '%s' \"\$1\" | grep -q additionalContext" _ "$out"
out="$(hook '{"hook_event_name":"UserPromptSubmit","prompt":"what is the weather"}')"
expect_eq "a prompt naming no repo file emits nothing" "" "$out"

expect_eq "malformed JSON is silent"  "" "$(hook 'not json')"
expect_eq "empty stdin is silent"     "" "$(hook '')"
expect_eq "a JSON array is silent"    "" "$(hook '[1,2,3]')"
expect_pass "malformed JSON still exits 0" \
    bash -c "printf 'not json' | cd '$REPO' && printf 'not json' | (cd '$REPO' && python3 -B '$REG_CLI' hook >/dev/null 2>&1)"

out="$(printf '%s' "$(post_json "$REPO/src/loaders.py")" \
       | (cd "$REPO" && REG_HOOK_DISABLE=1 python3 -B "$REG_CLI" hook 2>/dev/null))"
expect_eq "REG_HOOK_DISABLE silences the hook" "" "$out"

out="$(printf '%s' "$(post_json "$REPO/src/loaders.py")" \
       | (cd "$REPO" && REG_HOOK_DISABLE=1 REG_BIN="$REG" bash "$WRAP" 2>/dev/null))"
expect_eq "REG_HOOK_DISABLE silences the wrapper too" "" "$out"

out="$(printf '%s' "$(post_json "$REPO/src/loaders.py")" \
       | (cd "$REPO" && REG_BIN="$REG" bash "$WRAP" 2>/dev/null))"
expect_pass "the wrapper produces the same payload" \
    bash -c "printf '%s' \"\$1\" | grep -q additionalContext" _ "$out"
# A `uv tool` or pipx install puts a console script on PATH, not reg.py, and
# handing that to python3 is a SyntaxError the wrapper swallows into silence --
# every edit then reads as "no records apply". The pre-commit hooks learned this
# in TODO-0439; the Claude hook is the same case (TODO-0490). A shell shim stands
# in for the console script: python3 cannot read it, so only executing it works.
SHIM_DIR="$(mktemp -d "$SANDBOX_ROOT/shim.XXXXXX")"
printf '#!/usr/bin/env bash\nexec python3 %q "$@"\n' "$REG" > "$SHIM_DIR/reg"
chmod +x "$SHIM_DIR/reg"
out="$(printf '%s' "$(post_json "$REPO/src/loaders.py")" \
       | (cd "$REPO" && REG_BIN="$SHIM_DIR/reg" bash "$WRAP" 2>/dev/null))"
expect_pass "a REG_BIN naming a console script is executed, not fed to python3" \
    bash -c "printf '%s' \"\$1\" | grep -q additionalContext" _ "$out"
out="$(printf '%s' "$(post_json "$REPO/src/loaders.py")" \
       | (cd "$REPO" && env -u REG_BIN PATH="$SHIM_DIR:/usr/bin:/bin" bash "$WRAP" 2>/dev/null))"
expect_pass "...and so is one found on PATH" \
    bash -c "printf '%s' \"\$1\" | grep -q additionalContext" _ "$out"
out="$(printf '{}' | (cd "$REPO" && REG_BIN=/nope \
       PATH=/usr/bin:/bin bash "$WRAP" 2>/dev/null))"
expect_eq "without a session id, the wrapper is silent when reg cannot be located" "" "$out"
expect_pass "the wrapper still exits 0 when reg cannot be located" \
    bash -c "printf '{}' | (cd '$REPO' && REG_BIN=/nope PATH=/usr/bin:/bin bash '$WRAP' >/dev/null 2>&1)"
# ...but not in silence (TODO-0436): with no CLI, "no records apply" and "the
# registry was never consulted" printed the same nothing. Once per session.
NOCLI_XDG="$(mktemp -d "$SANDBOX_ROOT/xdg.XXXXXX")"
nocli() {  # nocli <session> [event] -> the wrapper's stdout with no reg to find
    printf '{"session_id":"%s","hook_event_name":"%s","tool_input":{"file_path":"x"}}' "$1" "${2:-PostToolUse}" \
      | (cd "$REPO" && XDG_RUNTIME_DIR="$NOCLI_XDG" REG_BIN=/nope \
         PATH=/usr/bin:/bin bash "$WRAP" 2>/dev/null)
}
out="$(nocli s-one)"
expect_pass "with no CLI, the first call of a session says so, as hook JSON" \
    bash -c 'python3 -c "import json,sys; d=json.load(sys.stdin)[\"hookSpecificOutput\"]; assert d[\"hookEventName\"]==\"PostToolUse\"; assert \"NOT consulted\" in d[\"additionalContext\"] and \"/nope\" in d[\"additionalContext\"]" <<<"$1"' _ "$out"
expect_eq "...and the second call of that session says nothing" "" "$(nocli s-one)"
expect_pass "...while another session is told again" bash -c '[[ "$1" == *"NOT consulted"* ]]' _ "$(nocli s-two UserPromptSubmit)"
expect_eq "an event with no context channel gets nothing" "" "$(nocli s-three PreToolUse)"
# A REG_BIN that is there but cannot run: bash's failed exec exited 126, and the
# session was never told the registry was skipped.
BROKEN_DIR="$(mktemp -d "$SANDBOX_ROOT/broken.XXXXXX")"
printf '#!/usr/bin/env bash\nexit 0\n' > "$BROKEN_DIR/reg-noexec"            # no +x
printf '#!/nonexistent/python3\n' > "$BROKEN_DIR/reg-gone" && chmod +x "$BROKEN_DIR/reg-gone"
broken() {  # broken <reg> <session> -> "<rc>|<stdout>"
    local out rc
    out="$(printf '{"session_id":"%s","hook_event_name":"PostToolUse","tool_input":{"file_path":"x"}}' "$2" \
      | (cd "$REPO" && XDG_RUNTIME_DIR="$NOCLI_XDG" REG_BIN="$1" PATH=/usr/bin:/bin bash "$WRAP" 2>/dev/null))"
    rc=$?
    printf '%s|%s' "$rc" "$out"
}
out="$(broken "$BROKEN_DIR/reg-noexec" b-one)"
expect_pass "a REG_BIN without its execute bit exits 0 and says so" \
    bash -c '[[ "$1" == 0\|*"cannot be executed"*"NOT consulted"* ]]' _ "$out"
out="$(broken "$BROKEN_DIR/reg-gone" b-two)"
expect_pass "a REG_BIN whose interpreter is gone exits 0 and says so" \
    bash -c '[[ "$1" == 0\|*"could not run"*"NOT consulted"* ]]' _ "$out"
expect_pass "...pointing at the stderr log that holds why" \
    bash -c '[[ "$1" == *"stderr.log"* ]]' _ "$out"
# Session state files were never removed; under the TMPDIR fallback
# the directory grew without limit. A new session prunes those a week old.
PRUNE_XDG="$(mktemp -d "$SANDBOX_ROOT/xdg.XXXXXX")"
mkdir -m 700 "$PRUNE_XDG/reg-hook"
: > "$PRUNE_XDG/reg-hook/old-session"; : > "$PRUNE_XDG/reg-hook/errors.log"; : > "$PRUNE_XDG/reg-hook/recent-session"
touch -d '8 days ago' "$PRUNE_XDG/reg-hook/old-session" "$PRUNE_XDG/reg-hook/errors.log"
touch -d '6 days ago' "$PRUNE_XDG/reg-hook/recent-session"
printf '{"session_id":"fresh","hook_event_name":"PostToolUse","tool_input":{"file_path":"%s"}}' "$REPO/src/loaders.py" \
    | (cd "$REPO" && XDG_RUNTIME_DIR="$PRUNE_XDG" python3 -B "$REG_CLI" hook >/dev/null 2>&1)
expect_pass "a new session prunes state a week old" test ! -e "$PRUNE_XDG/reg-hook/old-session"
expect_pass "...keeps what is younger" test -e "$PRUNE_XDG/reg-hook/recent-session"
expect_pass "...keeps the logs doctor reads" test -e "$PRUNE_XDG/reg-hook/errors.log"
expect_pass "...and writes its own" test -e "$PRUNE_XDG/reg-hook/fresh"

# ---------------------------------------------------------------------------
printf '\n=== markers in prose are not markers ===\n'
# Found by dogfooding on the first real repository: a `@reg 0008` inside a
# docstring, a SKILL.md example or a test fixture is documentation ABOUT the
# format, not an anchor. Reporting those as dangling makes lint cry wolf on
# exactly the repo that documents the tool, and a linter people learn to ignore
# is worse than no linter.
REPO="$(new_repo)"
mk "$REPO" fallback "Anchored" eliminated --affects 'src/*.py' >/dev/null
printf 'See `@reg 4242` for the format.\n' > "$REPO/README.md"
expect_pass "a marker in Markdown is ignored by default" reg_q "$REPO" lint
printf '# @reg 4242\n' >> "$REPO/src/other.py"
expect_fail "the same marker in code is still an error" reg_q "$REPO" lint

REPO="$(new_repo)"
mk "$REPO" fallback "Anchored" eliminated --affects 'src/*.py' >/dev/null
printf '# @reg 4242\n' >> "$REPO/src/other.py"
expect_fail "an unexcluded path reports the dangling marker" reg_q "$REPO" lint
# marker_exclude is the last key init writes, so an extra list item appends to it.
printf '  - "src/other.py"\n' >> "$REPO/.reg/config"
expect_pass "extending marker_exclude silences it" reg_q "$REPO" lint
# A second `marker_exclude:` key must be REFUSED, not silently half-read.
printf 'marker_exclude:\n  - "x"\n' >> "$REPO/.reg/config"
expect_fail "a duplicate config key is refused" reg_q "$REPO" lint

# --- an atomic temp is not a file the marker scan reads ---------------------
#
# `atomic.py` writes `.<basename>.<rand>.tmp` in the TARGET's directory, so a
# SIGKILL mid-`reg new` leaves one in a record dir. `Store.load` globs `*.md`
# and never sees it, but `iter_repo_files` has no extension filter and the
# default `marker_exclude` does not cover `.tmp` -- so the `@reg` marker in the
# dead record's body was read as an anchor, and `reg lint`, the BLOCKING gate,
# reported a marker naming no record. A crashed write must not wedge the commit
# gate until someone finds a hidden file.
#
# Two assertions, because the first cannot stand alone: a scan that reads
# nothing at all would also pass it.
REPO="$(new_repo)"
printf '@reg 9999\n' > "$REPO/docs/registry/.X.md.abc.tmp"
expect_pass "a marker in an atomic .tmp leftover is not scanned" reg_q "$REPO" lint
printf '# @reg 9999\n' >> "$REPO/src/other.py"
expect_fail "... while the same marker in a .sh-style source file still errors" \
    reg_q "$REPO" lint

# --- `reg init` must not truncate the config it then refuses to write --------
#
# `Config.dump()` is round-trip checked and RAISES. Called from inside
# `open(cfg_path, "w")` the truncation has already happened, leaving
# `.reg/config` as a single comment line -- and that failure is silent in the
# worst way: the repo still looks initialised, every setting reverts to its
# default, and `reg lint` reports `0 record(s), no findings` at exit 0 while the
# records sit on disk. The gate is total for records; this is its one production
# caller that could destroy the file before the gate could refuse.
#
# Two assertions, because the first cannot stand alone: a refusal that wrote
# nothing and a refusal that wrote a *correct* file are indistinguishable by
# exit status.
INITREPO="$(mktemp -d "$SANDBOX_ROOT/reginit.XXXXXX")"
git -C "$INITREPO" init -q .
reg_q "$INITREPO" init
cp "$INITREPO/.reg/config" "$INITREPO/config.before"

expect_fail "init refuses a langset its own parser would not read back" \
    reg_q "$INITREPO" init --force --langset "$(printf 'a\nb')"
expect_pass "and the existing config is left byte-identical" \
    cmp -s "$INITREPO/.reg/config" "$INITREPO/config.before"

# The control: a value the gate ACCEPTS must still be written, or the pair
# above would pass on an `init` that refuses everything.
expect_pass "a value needing quoting is still written" \
    reg_q "$INITREPO" init --force --langset 'x: y'
expect_fail "and the config really changed" \
    cmp -s "$INITREPO/.reg/config" "$INITREPO/config.before"

# `py"` sat in the refusing half until `_quote_if_needed` learned to encode a
# value ending in a quote. It is the config half of the same fix: `Config.dump`
# goes through the identical gate, so a value the encoder cannot spell takes
# `reg init` down rather than one record.
cp "$INITREPO/.reg/config" "$INITREPO/config.before"
expect_pass "a langset ending in a quote is written, not refused" \
    reg_q "$INITREPO" init --force --langset 'py"'
expect_fail "and that config changed too" \
    cmp -s "$INITREPO/.reg/config" "$INITREPO/config.before"
expect_eq "and it reads back through Config.load exactly as given" 'py"' \
    "$(python3 -c "import sys; sys.path.insert(0, '$REPO_ROOT'); \
       from reglib import store; print(store.Config.load('$INITREPO').langset)")"
rm -rf "$INITREPO"

# ---------------------------------------------------------------------------
printf '\n=== the format-contract surface is gone, and stays gone ===\n'
# Deletion is verified by BEHAVIOUR, not by grepping for absence: an argparse
# remnant left behind would still parse `reg schema` and answer, and no
# grep over the source would see it. See ADR-0150 for why the subsystem went.
GONE="$(new_repo)"
expect_fail "reg schema is not a command" \
    reg_q "$GONE" schema list
expect_fail "reg new --format is not an option" \
    reg_q "$GONE" new --kind decision --title t --disposition accepted \
        --affects 'src/loaders.py' --format csv
expect_fail "kind 'format' is not a kind" \
    reg_q "$GONE" new --kind format --title t --disposition assumed \
        --affects 'src/loaders.py'
expect_fail "reg new --reads is not an option" \
    reg_q "$GONE" new --kind decision --title t --disposition accepted \
        --affects 'src/loaders.py' --reads '**/*.csv'
# The control: the same `new` without those flags still writes a record, or the
# three above would pass on a CLI that refuses everything.
expect_pass "and reg new without them still works" \
    reg_q "$GONE" new --kind decision --title t --disposition accepted \
        --affects 'src/loaders.py'

# ---------------------------------------------------------------------------
printf '\n=== a number is never re-issued, and a record is never overwritten ===\n'
# 2026-09-09 audit, three independent holes behind one invariant: `next_number()`
# maxed over PARSED records from a FLAT listing, `cmd_new` never consulted
# `st.errors`, and `Store.write` opened with mode "w". So a record with a
# frontmatter typo dropped out of the count, its number was re-issued, and the
# write then TRUNCATED the hand-written file that still held it -- at exit 0,
# with the only evidence being a record that had silently become a different one.

# --- an unreadable record blocks allocation, and survives it ----------------
REPO="$(new_repo)"
mk "$REPO" fallback "One" eliminated --affects 'src/*.py' >/dev/null
mk "$REPO" fallback "Two" eliminated --affects 'src/*.py' >/dev/null
BROKEN="$REPO/docs/registry/FLBK-0002-two.md"
# `': '` in a bare value is exactly the typo the parser refuses -- and the file
# keeps its name, so the re-issued number lands on this very path.
sed -i 's/^title: Two$/title: Two: broken/' "$BROKEN"
BEFORE="$(mktemp "$SANDBOX_ROOT/broken.XXXXXX")"
cp "$BROKEN" "$BEFORE"
expect_fail "reg new refuses to allocate while a record cannot be read" \
    mk "$REPO" fallback "Two" eliminated --affects 'src/*.py'
out="$(mk "$REPO" fallback "Two" eliminated --affects 'src/*.py' 2>&1)"
expect_pass "the refusal names the file it could not read" \
    bash -c "printf '%s' \"\$1\" | grep -q 'FLBK-0002-two.md'" _ "$out"
expect_pass "and says why a number may not be allocated over it" \
    bash -c "printf '%s' \"\$1\" | grep -q 'can collide with it'" _ "$out"
# The assertion the exit status cannot make: a refusal that wrote nothing and a
# refusal that overwrote the record are indistinguishable by rc alone.
expect_pass "the unreadable record is left byte-identical" \
    cmp -s "$BROKEN" "$BEFORE"
# The control: the refusal is about the broken file, not about `new` itself.
expect_pass "repairing it lets allocation resume at 0003" \
    bash -c "sed -i 's/^title: Two: broken\$/title: Two/' '$BROKEN'; python3 -B '$REG_CLI' --root '$REPO' new --kind fallback --title Three --disposition eliminated --affects 'src/*.py' >/dev/null 2>&1 && test -f '$REPO/docs/registry/FLBK-0003-three.md'"

# --- a record filed one level down is still a record ------------------------
# The filename carries the id; the depth carries nothing. A flat listing made a
# record in `docs/registry/2026/` invisible to the counter while it sat in git.
REPO="$(new_repo)"
mk "$REPO" fallback "One" eliminated --affects 'src/*.py' >/dev/null
mk "$REPO" fallback "Two" eliminated --affects 'src/*.py' >/dev/null
mkdir -p "$REPO/docs/registry/2026"
mv "$REPO/docs/registry/FLBK-0002-two.md" "$REPO/docs/registry/2026/FLBK-0002-two.md"
n="$(reg "$REPO" lint 2>&1 | sed -n 's/^\([0-9][0-9]*\) record(s).*/\1/p')"
expect_eq "lint still counts a record filed in a subdirectory" "2" "$n"
expect_pass "and the next allocation is 0003, not 0002" \
    bash -c "python3 -B '$REG_CLI' --root '$REPO' new --kind fallback --title Three --disposition eliminated --affects 'src/*.py' >/dev/null 2>&1; test -f '$REPO/docs/registry/FLBK-0003-three.md'"
expect_pass "the subdirectory record was not overwritten" \
    test -f "$REPO/docs/registry/2026/FLBK-0002-two.md"

# --- a filename id counts even when nothing in the file parses --------------
# Asserted against `Store.next_number()` rather than through `reg new`, because
# `cmd_new` now refuses outright while any record is unreadable. The two guards
# are independent on purpose: this one is what still prevents the collision if
# the refusal is ever relaxed.
REPO="$(new_repo)"
mk "$REPO" fallback "One" eliminated --affects 'src/*.py' >/dev/null
printf 'not: a: record\n' > "$REPO/docs/registry/FLBK-0007-x.md"
got="$(python3 -c '
import sys
sys.path.insert(0, sys.argv[1])
from reglib import store
st = store.Store(sys.argv[2]).load()
print(len(st.errors), st.next_number())
' "$REPO_ROOT" "$REPO")"
expect_eq "an unparseable file still reserves its filename number" "1 8" "$got"

# --- Store.write refuses to truncate a record that is already there ---------
# The one claim nothing above could make: revert `write` to mode "w" and every
# assertion in this section still passes, because `cmd_new` refuses before it
# reaches the write and the subdirectory case allocates a free number. So the
# guard is exercised where it lives -- two writes of the same record, no CLI in
# the way -- and the second must refuse WITHOUT touching what the first wrote.
REPO="$(new_repo)"
got="$(python3 -c '
import os, sys
sys.path.insert(0, sys.argv[1])
from reglib import store
from reglib.record import Record

def mkrec(body):
    rec = Record(meta={"id": "FLBK-0042", "kind": "fallback", "title": "Twice",
                       "disposition": "eliminated", "affects": ["src/*.py"],
                       "created": "2026-01-01"},
                 body=body)
    rec.number, rec.prefix = 42, "FLBK"
    return rec

root = sys.argv[2]
st = store.Store(root).load()
path = st.write(mkrec("the argument someone wrote by hand"))
before = open(os.path.join(root, path), "rb").read()
try:
    st.write(mkrec("a different record that took the same number"))
except store.StoreError:
    same = open(os.path.join(root, path), "rb").read() == before
    print("refused", "intact" if same else "CLOBBERED")
else:
    print("overwrote", "silently")
' "$REPO_ROOT" "$REPO")"
expect_eq "a second write to a record path refuses and leaves it intact" \
    "refused intact" "$got"
# The control: the same guard must not refuse a genuinely new path, or the
# assertion above would pass on a `write` that never writes anything.
expect_pass "and a path with no record on it is still written" \
    bash -c "test -f '$REPO/docs/registry/FLBK-0042-twice.md'"
expect_pass "an explicit overwrite=True replaces it" \
    bash -c "python3 -c '
import sys
sys.path.insert(0, sys.argv[1])
from reglib import store
from reglib.record import Record
rec = Record(meta={\"id\": \"FLBK-0042\", \"kind\": \"fallback\", \"title\": \"Twice\",
                   \"disposition\": \"eliminated\", \"affects\": [\"src/*.py\"],
                   \"created\": \"2026-01-01\"}, body=\"replaced on purpose\")
rec.number, rec.prefix = 42, \"FLBK\"
store.Store(sys.argv[2]).load().write(rec, overwrite=True)
' '$REPO_ROOT' '$REPO' && grep -q 'replaced on purpose' '$REPO/docs/registry/FLBK-0042-twice.md'"

# ---------------------------------------------------------------------------
printf '\n=== the recursive record walk skips junk trees and visits each file once ===\n'
# Both halves are regressions of the SAME change: making the record listing
# recursive (ADR-0246) gave the walk two obligations a flat listdir never had.
# Neither is visible in normal use -- they need a junk tree or a nested config --
# and both surface as a BLOCKING duplicate-id, so they fail the whole lint pass.

# --- a record dir's junk trees are out of scope, here as everywhere ---------
# `dirnames[:]` pruned against `config.skip_dirs`, which is only the repo's
# EXTRA names; the built-in set (.git, node_modules, __pycache__, .venv, ...)
# lives in `anchors.SKIP_DIRS` and is applied to the anchor side via
# `effective_skip_dirs`. So a vendored copy of a record -- exactly what
# `node_modules` is full of -- was loaded and counted, and the two halves
# disagreed about what exists.
REPO="$(new_repo)"
mk "$REPO" fallback "One" eliminated --affects 'src/*.py' >/dev/null
mkdir -p "$REPO/docs/registry/node_modules/pkg" "$REPO/docs/registry/.git"
cp "$REPO/docs/registry/FLBK-0001-one.md" "$REPO/docs/registry/node_modules/pkg/"
cp "$REPO/docs/registry/FLBK-0001-one.md" "$REPO/docs/registry/.git/"
n="$(reg "$REPO" lint 2>&1 | sed -n 's/^\([0-9][0-9]*\) record(s).*/\1/p')"
expect_eq "a record vendored into a junk tree is not counted" "1" "$n"
expect_pass "and lint stays clean rather than blocking on it" \
    reg_q "$REPO" lint
# The control: the pruning is about the built-in names, not about depth. The
# subdirectory case above must keep working, or this could pass on a walk that
# had simply gone flat again.
mkdir -p "$REPO/docs/registry/2026"
mv "$REPO/docs/registry/FLBK-0001-one.md" "$REPO/docs/registry/2026/FLBK-0001-one.md"
n="$(reg "$REPO" lint 2>&1 | sed -n 's/^\([0-9][0-9]*\) record(s).*/\1/p')"
expect_eq "an ordinary subdirectory is still walked" "1" "$n"

# --- nested record dirs must not load the same file twice -------------------
# `reg init --record-dir docs` writes record_dirs: [docs] beside the default
# adr_dir: docs/adr -- a config that linted clean while the listing was flat.
# Recursion made `docs` contain `docs/adr`, so every ADR was visited from both
# and lint reported `duplicate-id` naming ONE file as two records.
NESTED="$(mktemp -d "$SANDBOX_ROOT/nested.XXXXXX")"
mkdir -p "$NESTED/src"
printf 'x = 1\n' > "$NESTED/src/loaders.py"
python3 -B "$REG_CLI" --root "$NESTED" init --record-dir docs >/dev/null 2>&1
reg "$NESTED" new --kind decision --title Two --disposition accepted \
    --affects 'src/*.py' --reason r --reopen-when 'test -e x' >/dev/null
n="$(reg "$NESTED" lint 2>&1 | sed -n 's/^\([0-9][0-9]*\) record(s).*/\1/p')"
expect_eq "a record reachable from two record dirs is loaded once" "1" "$n"
expect_pass "so a nested adr_dir does not manufacture a duplicate id" \
    reg_q "$NESTED" lint
# The control: dedupe is per PATH, so two genuinely different files sharing a
# number must still be reported -- or the assertion above would pass on a lint
# that had stopped checking for duplicates at all.
cp "$NESTED/docs/adr/ADR-0001-two.md" "$NESTED/docs/ADR-0001-copy.md"
expect_fail "two distinct files on one number are still a duplicate-id" \
    reg_q "$NESTED" lint

# ---------------------------------------------------------------------------
printf '\n=== the blocking rules check what they claim ===\n'
# Six small correctness fixes in the Class 1 pass and its neighbours. Every one
# of them had the same shape: a rule that reported clean because it was asking
# a question next to the one it advertised. A blocking check that cannot fire
# on its own subject is worse than an absent one -- it is believed.

# --- a pattern with no gloss is refused, not written blank -----------------
# `cmd_new` wrote `pattern_gloss: ""` whenever --pattern was given, and
# `validate` asked whether the KEY was present. So the two agreed perfectly and
# neither one looked at the value: `--pattern P-0007` alone produced a record
# that linted clean while saying nothing about the shape it claimed to be an
# instance of -- which is the whole job of the gloss when the global pattern is
# later rewritten.
REPO="$(new_repo)"
expect_fail "--pattern with no --pattern-gloss is refused" \
    reg_q "$REPO" new --kind fallback --title 'Coerced' --disposition eliminated \
        --affects 'src/*.py' --pattern P-0007
expect_pass "--pattern with a gloss is written" \
    reg_q "$REPO" new --kind fallback --title 'Coerced' --disposition eliminated \
        --affects 'src/*.py' --pattern P-0007 --pattern-gloss 'unknown coerced to a number'
expect_pass "and no record on disk carries an empty gloss" \
    bash -c "! grep -rq \"pattern_gloss: ''\" '$REPO/docs'"
# The same emptiness a hand-written record can carry. `_is_blank`, not `not
# value`: whitespace passes a truthiness test and reads as absent everywhere
# else, which is the worst of both.
REC="$REPO/docs/registry/FLBK-0001-coerced.md"
sed -i "s|^pattern_gloss: .*|pattern_gloss: '   '|" "$REC"
expect_fail "a whitespace-only gloss is a finding too" reg_q "$REPO" lint

# --- the id grammar lives in record.py, and filenames are read with it -----
# `filename-mismatch` read `base.split("-")[1]`, so it needed a SECOND dash
# before it had an id to compare -- and a record renamed by hand to
# `FLBK-0009.md`, slug and all, was skipped by the one check that exists to
# catch a renumber.
REPO="$(new_repo)"
mk "$REPO" fallback "Renamed" eliminated --affects 'src/*.py' >/dev/null
mv "$REPO/docs/registry/FLBK-0001-renamed.md" "$REPO/docs/registry/FLBK-0009.md"
expect_fail "a ONE-DASH filename disagreeing with the id field is an error" \
    reg_q "$REPO" lint
mv "$REPO/docs/registry/FLBK-0009.md" "$REPO/docs/registry/FLBK-0001.md"
expect_pass "a one-dash filename that agrees with it is clean" \
    reg_q "$REPO" lint
# The grammar itself: one definition, three consumers. A prefix widened in
# `record` and forgotten in `anchors` fails silently -- the marker is simply
# never found again.
expect_pass "the marker regex is built from record's id grammar" \
    reglib "from reglib import record, anchors; assert record.ID_PREFIX in anchors.MARKER_RE.pattern"
expect_pass "so is the citation regex's number half" \
    reglib "from reglib import lint, record; assert record.MINTED_ID_NUMBER in lint._REF_RE.pattern"
# And it is the MINTED number, not the typed one. The two are separate
# contracts: `reg show 12` and `@reg 12` resolve a bare short number by design
# (ADR-0226), while nothing was ever minted as `ADR-00`. Sharing one pattern is
# what made the linter read `ADR-00nn` as a citation.
expect_fail "a citation is not matched with the permissive typed-lookup number" \
    reglib "from reglib import lint, record; assert record.ID_NUMBER in lint._REF_RE.pattern"
expect_pass "the typed-lookup number stays permissive for reg show / @reg" \
    reglib "from reglib import record; assert record.parse_id('12') == (None, 12)"
# The prefix half of a citation stays the LIVE table rather than the generic
# class, and that asymmetry is load-bearing: `[A-Z]{3,4}-\d{1,6}` also
# describes `UTF-8`, so a record whose prose named one would report a
# dangling-reference -- an ERROR about text that cites nothing.
REPO="$(new_repo)"
mk "$REPO" assumption "Encodings" guarded --affects 'src/*.py' \
    --body 'Everything here is UTF-8, and ISO-9001 is not a record either.' >/dev/null
expect_pass "prose naming UTF-8 is not read as a citation" reg_q "$REPO" lint
# The NUMBER half has the same asymmetry, found the hard way: a record whose
# title discussed the token `ADR-00nn` and whose reopen_when held
# `grep -oE 'ADR-00(0[1-9]|...)'` had `ADR-00` matched out of the middle of
# both and was reported as citing a record numbered 00. A citation carries the
# minted four-to-six-digit form or it is not a citation.
REPO="$(new_repo)"
mk "$REPO" decision "127 bare ADR-00nn tokens resolve wrongly" accepted \
    --affects 'src/*.py' \
    --reopen-when "test \$(grep -oE 'ADR-00(0[1-9]|[1-3][0-9])' f | wc -l) -ne 127" >/dev/null
expect_pass "a specimen like ADR-00nn is not read as a citation" reg_q "$REPO" lint
# The rule must still fire, or the fix above is just a way to switch it off.
REPO="$(new_repo)"
mk "$REPO" assumption "The rest of the argument is in ADR-9999" guarded \
    --affects 'src/*.py' >/dev/null
expect_fail "a minted-shaped id naming no record still fires" reg_q "$REPO" lint
# Both boundaries are [A-Za-z0-9_]. A trailing `(?![0-9])` alone let
# `ADR-0012abc` cite ADR-0012, which is the leading lookbehind's rule broken on
# the other side.
REPO="$(new_repo)"
mk "$REPO" assumption "Suffixed" guarded --affects 'src/*.py' \
    --body 'The token ADR-0012abc cites no record.' >/dev/null
expect_pass "an id with a word character glued to it is not a citation" \
    reg_q "$REPO" lint
# A trailing `-` is NOT a boundary violation, deliberately: that is how a record
# FILENAME continues, and naming a record's file in prose is citing it.
REPO="$(new_repo)"
mk "$REPO" assumption "Filename form" guarded --affects 'src/*.py' \
    --body 'See ADR-0012-the-slug and ADR-0013. Also ADR-0014'"'"'s argument.' >/dev/null
# Asserted by the ids the finding NAMES, not by the exit code: three citations
# share one repo, so a non-zero exit would be satisfied by any one of them.
out="$(python3 -B "$REG_CLI" --root "$REPO" lint 2>&1)"
expect_pass "the filename form ADR-0012-slug is a citation" \
    bash -c "printf '%s' \"\$1\" | grep -q 'ADR-0012'" _ "$out"
expect_pass "so is a bare id ending a sentence" \
    bash -c "printf '%s' \"\$1\" | grep -q 'ADR-0013'" _ "$out"
expect_pass "and one carrying a possessive apostrophe" \
    bash -c "printf '%s' \"\$1\" | grep -q 'ADR-0014'" _ "$out"

# --- shell symbols: every definition form, and comments are not code -------
# `bad-symbol` is an ERROR, so both directions cost. It could not see
# `function name {` -- the form with no parentheses at all -- and reported a
# function sitting in the file as missing; and it read a commented-out
# definition as a definition, resolving an anchor to code that no longer runs.
REPO="$(new_repo)"
cat > "$REPO/src/lib.sh" <<'SH'
#!/usr/bin/env bash
function ks_style {
    return 0
}
function both_forms() {
    return 0
}
posix_style() {
    return 0
}
# retired_helper() { return 0; }
SH
sym_ok() {  # sym_ok <name> -- does an anchor to src/lib.sh::<name> lint clean?
    local d; d="$(new_repo)"
    cp "$REPO/src/lib.sh" "$d/src/lib.sh"
    reg_q "$d" new --kind assumption --title "Anchored to $1" --disposition guarded \
        --affects 'src/*.sh' --symbol "src/lib.sh::$1" && reg_q "$d" lint
}
expect_pass "'function name {' resolves"    sym_ok ks_style
expect_pass "'function name()' resolves"    sym_ok both_forms
expect_pass "'name()' still resolves"       sym_ok posix_style
expect_fail "a definition left in a comment does not" sym_ok retired_helper

# --- a skipped langset line is reported, not silently dropped --------------
# load_tools returns (specs, errors); load_langset returned the rules alone
# while tools.py's docstring claimed the two agreed. So a rule whose regex
# stopped compiling simply stopped matching, and a scan that reported nothing
# looked exactly like a scan that found nothing.
REPO="$(new_repo)"
printf 'value = count or 0\n' > "$REPO/src/one.py"
printf 'value = count or 0\n' > "$REPO/src/two.py"
LS_BAD="$(mktemp -d "$SANDBOX_ROOT/lsbad.XXXXXX")"
printf 'or-zero\t\\bor\\s+0\\b\tunknown becomes zero\n' > "$LS_BAD/python.conf"
printf 'malformed-no-tabs-here\n'                       >> "$LS_BAD/python.conf"
printf 'bad-regex\t[unclosed\tdoes not compile\n'       >> "$LS_BAD/python.conf"
LS_OK="$(mktemp -d "$SANDBOX_ROOT/lsok.XXXXXX")"
printf 'or-zero\t\\bor\\s+0\\b\tunknown becomes zero\n' > "$LS_OK/python.conf"
scan_with() { (cd "$REPO" && REG_LANGSETS_DIR="$1" python3 -B "$REG_CLI" scan "${@:2}" 2>&1); }

out="$(scan_with "$LS_BAD" src/one.py)"
expect_pass "a malformed langset line is reported" \
    bash -c "printf '%s' \"\$1\" | grep -q 'line skipped'" _ "$out"
expect_pass "an uncompilable rule names itself" \
    bash -c "printf '%s' \"\$1\" | grep -q 'bad-regex'" _ "$out"
expect_pass "and the good rule in the same file still fires" \
    bash -c "printf '%s' \"\$1\" | grep -q 'or-zero'" _ "$out"
out="$(scan_with "$LS_OK" src/one.py)"
expect_fail "a clean langset reports nothing skipped" \
    bash -c "printf '%s' \"\$1\" | grep -q 'line skipped'" _ "$out"
# ONCE, not once per file. The langset is loaded once and cached; reporting
# from the scan loop instead would print two identical lines for two files and
# 200 for a whole tree, which is how a real diagnostic becomes scrollback.
n="$(scan_with "$LS_BAD" src/one.py src/two.py | grep -c 'expected three TAB-separated')"
expect_eq "each error prints once, not once per scanned file" "1" "$n"
# The whole file being unreadable is the quietest case of all: no rules, every
# file of that language skipped, and "0 scanned file(s)" as the report.
out="$(scan_with "$SANDBOX_ROOT/no-such-langset-dir" src/one.py)"
expect_pass "an absent langset is reported rather than scanned past" \
    bash -c "printf '%s' \"\$1\" | grep -q 'cannot read langset'" _ "$out"
expect_pass "and scan still exits 0 -- a broken ruleset is not a finding" \
    bash -c "cd '$REPO' && REG_LANGSETS_DIR='$SANDBOX_ROOT/no-such-langset-dir' \
             python3 -B '$REG_CLI' scan src/one.py >/dev/null 2>&1"

# --- the kinds are counted, never spelled out ------------------------------
# The rule blurb said "one of the six" beside a table of five, and `init` wrote
# a README naming `FMT` -- a kind removed with the per-filetype contract
# subsystem (ADR-0150). Both are lists of the kinds, and a list of the kinds is
# the one thing in this tool that cannot be written down twice.
expect_pass "the unknown-kind blurb counts the kinds that exist" \
    reglib "from reglib import lint, record; assert str(len(record.KINDS)) in lint.RULES['unknown-kind'][1]"
expect_fail "it no longer claims six of them" \
    reglib "from reglib import lint; assert 'six' in lint.RULES['unknown-kind'][1]"
REPO="$(new_repo)"
expect_pass "the README init writes lists a live prefix" \
    grep -q '`TODO`' "$REPO/docs/registry/README.md"
expect_fail "and names no kind reg new would refuse" \
    grep -q 'FMT' "$REPO/docs/registry/README.md"
expect_pass "this repo's own README says the same thing" \
    bash -c "diff <(sed -n '6p' '$REPO/docs/registry/README.md') \
                  <(sed -n '6p' '$REPO_ROOT/docs/registry/README.md')"

# --- schema surface with nothing behind it ---------------------------------
# A column no writer fills is a promise the tool does not keep, and `severity`
# promised the exact axis `disposition` exists to replace: a register with a
# severity column drives accumulation, one with a disposition column drives
# elimination. `Store.numbers()` was the same shape with no callers at all.
expect_fail "FIELD_ORDER no longer carries the writerless 'severity' column" \
    reglib "from reglib import record; assert 'severity' in record.FIELD_ORDER"
expect_pass "every field a record is required to carry is still in it" \
    reglib "from reglib import record; assert set(record.COMMON_REQUIRED) <= set(record.FIELD_ORDER)"
expect_fail "Store.numbers(), which nothing called, is gone" \
    reglib "from reglib import store; assert hasattr(store.Store, 'numbers')"
expect_pass "Store.duplicates(), which lint calls, is not" \
    reglib "from reglib import store; assert hasattr(store.Store, 'duplicates')"
# `getattr(config, name, default)` on an attribute Config always sets is a
# second default nobody maintains: rename the attribute and the fallback
# answers for it forever, so the budget silently becomes 0 and the rule stops
# firing with nothing to show for it.
expect_pass "Config sets every attribute lint reads" \
    reglib "from reglib import store; c = store.Config(); [getattr(c, a) for a in \
            ('field_budget', 'field_budget_fields', 'marker_exclude', 'skip_dirs')]"
expect_fail "so lint reads them directly, not through a getattr default" \
    grep -q 'getattr(store.config' "$REPO_ROOT/reglib/lint.py"

# ---------------------------------------------------------------------------
printf '\n=== a configured directory has exactly one spelling ===\n'
# `docs/registry/`, `./docs/registry` and `docs/registry` name one directory
# and compared unequal. That is not cosmetic: `dir_for_kind` returns the
# configured string and the `wrong-dir` rule compares it against the dirname of
# the record it just wrote, so `reg init --record-dir docs/registry/` filed
# every record correctly and then reported each one as misfiled -- "belongs in
# docs/registry//, found in docs/registry" -- with nothing on disk to correct.
SLASHREPO="$(mktemp -d "$SANDBOX_ROOT/slash.XXXXXX")"
mkdir -p "$SLASHREPO/src"
printf 'x = 1\n' > "$SLASHREPO/src/a.py"
reg_q "$SLASHREPO" init --record-dir docs/registry/
expect_pass "a record dir given with a trailing slash takes a record" \
    reg_q "$SLASHREPO" new --kind fallback --title 'Slashed' --disposition eliminated \
        --affects 'src/*.py'
expect_pass "it landed in the directory that was asked for" \
    test -f "$SLASHREPO/docs/registry/FLBK-0001-slashed.md"
expect_pass "and lints clean instead of reporting itself misfiled" \
    reg_q "$SLASHREPO" lint
# Normalised on the way IN, so the file the next reader opens has one spelling.
expect_pass "the config records the directory without the slash" \
    grep -q '^  - docs/registry$' "$SLASHREPO/.reg/config"

# The ADR half, hand-edited -- which is how a config really drifts.
ADRREPO="$(new_repo)"
sed -i 's|^adr_dir: docs/adr$|adr_dir: ./docs/adr/|' "$ADRREPO/.reg/config"
expect_pass "a hand-written './docs/adr/' still routes a decision" \
    reg_q "$ADRREPO" new --kind decision --title 'Routed' --disposition accepted \
        --affects 'src/*.py'
expect_pass "and that store lints clean too" reg_q "$ADRREPO" lint

expect_eq "every spelling normalises to the same string" "docs/adr docs/adr docs/adr" \
    "$(reglib "from reglib import store; print(' '.join(store.Config({'adr_dir': s}).adr_dir \
       for s in ('docs/adr', './docs/adr/', 'docs/adr//')))")"
# Deduped AFTER normalising, which is the only order that works: `reg init`
# writes a README per entry and `Store.load` walks each one, so a directory
# listed twice was visited twice under two names.
expect_eq "all_dirs names a directory once, however each half spelled it" "docs/adr" \
    "$(reglib "from reglib import store; print(' '.join(store.Config(\
       {'record_dirs': ['docs/adr/'], 'adr_dir': './docs/adr'}).all_dirs))")"
# THE invariant, over every spelling of a directory that normalises away: the
# directory a new record is FILED in must be one `Store.load` WALKS. The two
# diverged when an entry normalising to "" was dropped -- `dir_for_kind` fell
# back to the literal "docs/registry" and `all_dirs` did not list it, so
# `reg new` wrote where nothing loads from, both records were handed FLBK-0001,
# and `reg lint` reported "0 record(s), no findings" over the collision. Asked
# as a property rather than per-case, because the hole was in a case nobody
# thought to enumerate.
dirs_agree() {
    python3 - <<'PYDIRS'
import os
import sys
sys.path.insert(0, os.environ["REPO_ROOT"])
from reglib import store

CASES = [
    {},                                   # the defaults
    {"record_dirs": ["./"]},              # what `reg init --record-dir ./` wrote
    {"record_dirs": ["."]},
    {"record_dirs": ["/"]},
    {"record_dirs": [""]},
    {"record_dirs": []},                  # no config file can spell this; Python can
    {"record_dirs": ["docs/registry/"]},
    {"record_dirs": ["docs/adr/"], "adr_dir": "./docs/adr"},
    {"adr_dir": "./"},
    {"adr_dir": ""},                      # the documented "no ADR directory"
]
bad = []
for case in CASES:
    cfg = store.Config(case)
    for kind in ("fallback", "decision"):
        got = cfg.dir_for_kind(kind)
        if got not in cfg.all_dirs:
            bad.append("%r: %s records are filed in %r, which all_dirs %r does not walk"
                       % (case, kind, got, cfg.all_dirs))
for line in bad:
    print("  " + line)
sys.exit(1 if bad else 0)
PYDIRS
}
expect_pass "the directory a record is filed in is always one that is walked" dirs_agree
# ... and the root spelling really is ".", not "" and not dropped: "" would be
# read as "unset" by `adr_dir` and would put `Store.load` on the repo root by
# accident rather than on purpose.
expect_eq "'./' is kept as the repo root, spelled '.'" ". docs/adr" \
    "$(reglib "from reglib import store; print(' '.join(store.Config({'record_dirs': ['./']}).all_dirs))")"
# A backslash is a filename character on POSIX, not a separator -- `norm_rel`
# converts `os.sep`, so this is left alone rather than silently rewritten.
expect_eq "a Windows separator is not translated on POSIX" 'docs\adr' \
    "$(reglib "from reglib import store; print(store.Config({'adr_dir': 'docs' + chr(92) + 'adr'}).adr_dir)")"

# The same invariant end to end, on the config `reg init --record-dir ./` used
# to write verbatim -- so this is an upgrade path, not a hypothetical. The
# symptom to look for is NOT an error: it is `reg lint` reporting
# "0 record(s), no findings" over two files that both claim FLBK-0001.
ROOTREPO="$(mktemp -d "$SANDBOX_ROOT/rootdir.XXXXXX")"
mkdir -p "$ROOTREPO/src"
printf 'x = 1\n' > "$ROOTREPO/src/a.py"
reg_q "$ROOTREPO" init --record-dir ./
expect_pass "a record dir of './' is written as the repo root, not dropped" \
    grep -q '^  - \.$' "$ROOTREPO/.reg/config"
FIRST_ROOT="$(reg "$ROOTREPO" new --kind fallback --title 'One' \
    --disposition eliminated --affects 'src/*.py')"
SECOND_ROOT="$(reg "$ROOTREPO" new --kind fallback --title 'Two' \
    --disposition eliminated --affects 'src/*.py')"
expect_eq "the first record filed at the root is FLBK-0001" \
    "FLBK-0001" "${FIRST_ROOT%% *}"
expect_eq "and the second is NOT handed the same number" \
    "FLBK-0002" "${SECOND_ROOT%% *}"
expect_eq "both are loaded, so the counter can see them" "2" \
    "$(reg "$ROOTREPO" lint | grep -oE '^[0-9]+ record' | grep -oE '^[0-9]+')"
expect_pass "and the store lints clean" reg_q "$ROOTREPO" lint
# The half that matters: a collision at the root is now REPORTED rather than
# invisible. Nothing loaded means nothing to compare, so lint could not tell.
cp "$ROOTREPO/FLBK-0001-one.md" "$ROOTREPO/FLBK-0001-copy.md"
expect_fail "a duplicate number at the root is an error, not silence" \
    reg_q "$ROOTREPO" lint

# --- a config error names the line the fault is on -------------------------
# `.reg/config` is a BARE header: no `---` fences, so its first line is line 1.
# Parsed through the record path it was line 2, and every number reported was
# one too high -- in a file that is mostly commented-out examples, that sends
# the reader to a comment and the real fault reads as fine.
LINEREPO="$(new_repo)"
printf 'langset: python\nadr_dir: docs/adr\n\tbad: tab\n' > "$LINEREPO/.reg/config"
expect_pass "a config error names its own line" \
    bash -c "python3 -B '$REG_CLI' --root '$LINEREPO' lint 2>&1 | grep -q 'line 3:'"
expect_fail "and not the line above it" \
    bash -c "python3 -B '$REG_CLI' --root '$LINEREPO' lint 2>&1 | grep -q 'line 4:'"
# A record's line numbers are counted from its opening fence and must not have
# moved with it: the same fault in a record is still line 3 of the FILE.
RECREPO="$(new_repo)"
mk "$RECREPO" fallback "Tabbed" eliminated --affects 'src/*.py' >/dev/null
REC="$RECREPO/docs/registry/FLBK-0001-tabbed.md"
sed -i "3i\\\\tbad: tab" "$REC"
expect_pass "a record error still counts from its opening fence" \
    bash -c "python3 -B '$REG_CLI' --root '$RECREPO' lint 2>&1 | grep -q 'line 3:'"
# And a config that kept a record's fences still loads, so one pasted out of a
# record is not a silent revert to every default.
printf -- '---\nlangset: python\nadr_dir: docs/adr\n---\n' > "$LINEREPO/.reg/config"
expect_pass "a fenced config still loads" reg_q "$LINEREPO" lint
expect_eq "and its values are the ones in the file" "python" \
    "$(reglib "from reglib import store; print(store.Config.load('$LINEREPO').langset)")"

# ---------------------------------------------------------------------------
printf '\n=== a write that cannot finish leaves the old file byte-identical ===\n'
# The render-before-truncate ordering was written down three separate times
# (3865c33, 4588184, 7e45640) and `add_tools` was STILL rendering inside
# `open(..., "w")`, so the ordering moved into one writer --
# `atomic.atomic_write_text` -- which renders nothing and can only be handed
# finished text.
#
# The property under test is not "the render refused"; it is that no failure of
# any kind can empty the target. An unwritable directory stages that without
# reaching inside the code under test, and it is exactly the case the old shape
# got wrong: write permission on a DIRECTORY governs creating and removing
# names, not writing through a name that already exists, so `open(existing,
# "w")` truncated and rewrote `.reg/tools` happily at exit 0. The atomic writer
# has to create a temp file there first, so it cannot even start.
ROREPO="$(new_repo)"
expect_pass "a tool is declared, so there is something to lose" \
    reg_q "$ROREPO" tool add jq
TOOLS_BEFORE="$(mktemp "$SANDBOX_ROOT/tools.XXXXXX")"
cp "$ROREPO/.reg/tools" "$TOOLS_BEFORE"
if [[ "$(id -u)" == "0" ]]; then
    # Not a pass. Mode bits do not deny root, so the assertions below would
    # succeed for the wrong reason and count as coverage that is not there.
    printf '  - SKIPPED (uid 0: a read-only directory does not stop root)\n'
else
    chmod 0500 "$ROREPO/.reg"
    expect_fail "tool add fails when its directory refuses a new file" \
        reg_q "$ROREPO" tool add git
    # The assertion the exit status cannot make: a refusal that wrote nothing
    # and a refusal that truncated the manifest first share an rc.
    expect_pass "and the manifest it could not replace is byte-identical" \
        cmp -s "$ROREPO/.reg/tools" "$TOOLS_BEFORE"
    # Restored here rather than in the EXIT trap: a 0500 directory defeats the
    # suite's own `rm -rf` and would leak the sandbox.
    chmod 0700 "$ROREPO/.reg"
fi
# The control: the same declaration must land once the directory allows it, or
# the refusal above would pass against a command that never writes at all.
expect_pass "and the same declaration lands once the directory allows it" \
    reg_q "$ROREPO" tool add git
expect_pass "so the manifest really did have something to change" \
    bash -c "! cmp -s '$ROREPO/.reg/tools' '$TOOLS_BEFORE'"

test_summary
