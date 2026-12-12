#!/usr/bin/env bash
# Description: Claude Code and Codex hook entry point for the `reg` decision
# registry. Surfaces the records governing a file at the moment it is touched.
#
# Codex runs this same script (`reg setup codex`, ADR-0504): its hooks take
# Claude's events, payload fields and additionalContext, and `reg hook` reads
# the files a Codex apply_patch names. Antigravity CLI runs it too (`reg setup
# agy`, ADR-0564): `reg hook` tells agy's camelCase payloads apart and answers
# in agy's shape, and the one message this script writes itself does the same.
#
# Wired to PostToolUse (Claude: Edit|Write|NotebookEdit; Codex: ^apply_patch$)
# and UserPromptSubmit. NOT
# PreToolUse: `hookSpecificOutput.additionalContext` -- the only channel that
# puts text into the model's context -- is documented for UserPromptSubmit,
# PostToolUse and Stop/SubagentStop, and PreToolUse's documented surface is
# permissionDecision only. Wiring this to PreToolUse would look right and
# inject nothing.
#
# Every failure path here exits 0; reg.py reports its own failures through
# additionalContext, and stderr is kept under `$XDG_RUNTIME_DIR/reg-hook/` when
# that directory exists. A registry that breaks an edit because its own hook
# threw is worse than one that says nothing.

set -uo pipefail

# The kill switch.
[[ -n "${REG_HOOK_DISABLE:-}" ]] && exit 0

# The payload, read once: reg is handed it below, and when reg cannot be run at
# all it is what says which session to tell.
_payload="$(cat)"

# Explicit-path-first, deliberately: a hook does not inherit a login shell's
# PATH, so probing PATH first would work interactively and fail under the very
# conditions this runs in.
#
# NOTHING here defaults to a guessed install location. The settings entry is
# `env REG_BIN=<path> bash <this script>`, so it carries the CLI it was wired
# against. A guessed path would not be a fallback but a second, invisible
# source of truth: wherever reg lives elsewhere it resolves to nothing and the
# hook goes silent, which is indistinguishable from "no records govern this
# file".
#
# REG_BIN, the same name the pre-commit hooks read: one concept, one spelling.
_reg_bin() {
    local c="${REG_BIN:-}"
    [[ -n "$c" && -f "$c" ]] && { printf '%s' "$c"; return 0; }
    # Last resort, and the only one that is not a path: a `reg` the operator
    # put on PATH themselves.
    c="$(command -v reg 2>/dev/null || true)"
    [[ -n "$c" && -x "$c" ]] && { printf '%s' "$c"; return 0; }
    return 1
}

# Without its CLI the hook still exits 0 -- it must never break the edit -- but
# no longer in silence. Silence here read exactly as "no records govern this
# file", which is ADR-0147's failure: quiet meaning "not checked" rather than
# "checked and clean" (TODO-0436). So it says so, ONCE per session: a marker
# per session id under the per-user state directory, the same one the dedup
# state uses.
_say_once() {
    local why="$1" payload="$_payload" event session dir agy=""
    event="$(sed -n 's/.*"hook_event_name"[[:space:]]*:[[:space:]]*"\([A-Za-z]*\)".*/\1/p' <<<"$payload" | head -1)"
    session="$(sed -n 's/.*"session_id"[[:space:]]*:[[:space:]]*"\([A-Za-z0-9._-]*\)".*/\1/p' <<<"$payload" | head -1)"
    if [[ -z "$event" ]]; then
        # agy: camelCase fields, and an answer on every call -- `{}` when there
        # is nothing to say, since agy reads a hook's stdout as JSON. Only
        # PreInvocation can carry a message to the model.
        event="$(sed -n 's/.*"hookEventName"[[:space:]]*:[[:space:]]*"\([A-Za-z]*\)".*/\1/p' <<<"$payload" | head -1)"
        session="$(sed -n 's/.*"conversationId"[[:space:]]*:[[:space:]]*"\([A-Za-z0-9._-]*\)".*/\1/p' <<<"$payload" | head -1)"
        [[ -n "$event" ]] || return 0
        agy=1
        [[ "$event" == PreInvocation ]] || { printf '{}\n'; return 0; }
    fi
    if [[ -n "$agy" ]]; then
        # Every return below this point is silence, and agy wants `{}` then.
        trap '[[ -n "$agy" ]] && printf "{}\n"; trap - RETURN' RETURN
    fi
    case "$event" in UserPromptSubmit|PostToolUse|PreInvocation) ;; *) return 0 ;; esac
    [[ -n "$session" && "$session" != "." && "$session" != ".." ]] || return 0
    dir="${XDG_RUNTIME_DIR:-}"
    if [[ -n "$dir" && -d "$dir" && -w "$dir" ]]; then
        dir="$dir/reg-hook"
    else
        dir="${XDG_CACHE_HOME:-$HOME/.cache}/reg-hook"
    fi
    # shellcheck disable=SC2174  # only reg-hook itself must be 0700; a parent
    # -p creates (~/.cache) is an ordinary directory and gets the umask.
    mkdir -m 700 -p "$dir" 2>/dev/null || return 0
    [[ -O "$dir" ]] || return 0
    # The markers are this branch's own; a week is longer than any session.
    find "$dir" -maxdepth 1 -name 'nocli-*' -type f -mtime +7 -delete 2>/dev/null
    [[ -e "$dir/nocli-$session" ]] && return 0
    : > "$dir/nocli-$session" 2>/dev/null || return 0
    local text="reg hook: $why, so the decision registry was NOT consulted this session -- no records were looked up for any file. Run \`reg query --file <path>\` by hand, or set REG_BIN in the settings entry that runs this hook so it can find reg. Said once per session."
    if [[ -n "$agy" ]]; then
        agy=""
        printf '{"injectSteps":[{"systemMessage":{"systemMessage":"%s"}}]}\n' "$text"
    else
        printf '{"hookSpecificOutput":{"hookEventName":"%s","additionalContext":"%s"}}\n' \
            "$event" "$text"
    fi
}

if ! REG="$(_reg_bin)"; then
    if [[ -n "${REG_BIN:-}" ]]; then
        _say_once "REG_BIN names ${REG_BIN//\"/} and there is no file there"
    else
        _say_once "no reg CLI was found (REG_BIN unset, none on PATH)"
    fi
    exit 0
fi
# reg.py is source and needs python3. Anything else -- the console script a
# `uv tool` or pipx install puts on PATH, a shell wrapper -- runs itself, with
# its own interpreter; python3 would read it as source and fail (TODO-0490, the
# same split the pre-commit hooks make in TODO-0439).
case "$REG" in
    *.py) command -v python3 >/dev/null 2>&1 \
              || { _say_once "python3 is not on PATH, and reg needs it"; exit 0; }
          _run=(python3 "$REG") ;;
    *)    [[ -x "$REG" ]] \
              || { _say_once "${REG//\"/} cannot be executed (no execute permission)"; exit 0; }
          _run=("$REG") ;;
esac

# stderr goes to the same trusted per-user directory the hook's dedup state
# uses, when it exists; /dev/null otherwise. Mode 700, because reg.py refuses
# a state directory anyone else can read (see _hook_state_dir).
#
# The append is PROVED before it is chosen, not assumed from a writable parent:
# a failed redirection on `exec` makes bash print to the real stderr and exit 1,
# which is the one thing this file exists to prevent. `{ true >>...; }` in a brace
# group so the 2>/dev/null covers the redirection error itself -- on the command
# alone, `>>` is applied before `2>` and the message still escapes.
_log=/dev/null
if [[ -n "${XDG_RUNTIME_DIR:-}" && -d "$XDG_RUNTIME_DIR" && -w "$XDG_RUNTIME_DIR" ]]; then
    # shellcheck disable=SC2174  # -m applies only to the deepest directory, which is
    # the only one -p can create here: the parent was just proved to exist.
    mkdir -m 700 -p "$XDG_RUNTIME_DIR/reg-hook" 2>/dev/null \
        && { true >>"$XDG_RUNTIME_DIR/reg-hook/stderr.log"; } 2>/dev/null \
        && _log="$XDG_RUNTIME_DIR/reg-hook/stderr.log"
fi
# Not exec: bash exits 126 or 127 when exec fails (an interpreter that is gone,
# a script that is not one), and the header's promise is exit 0. `reg hook`
# itself exits 0 on every path it controls, so any other status is reg not
# running at all, which is said once like a missing CLI.
"${_run[@]}" hook 2>>"$_log" <<<"$_payload"
rc=$?
if (( rc != 0 )); then
    _say_once "${REG//\"/} could not run (exit $rc$([[ "$_log" != /dev/null ]] && printf '; its stderr is in %s' "$_log"))"
fi
exit 0
