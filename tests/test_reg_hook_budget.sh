#!/usr/bin/env bash
# Description: What `reg hook` retrieves, in what order, and what it costs.
#
# The hook is the only place the registry speaks unbidden, so its output is a
# shared budget spent on behalf of every file in a payload. Four properties are
# pinned here and each one has a failure it prevents:
#
#   ORDER -- `for_path` used to sort ascending by number, so the oldest record
#   in a file was detailed first and the newest was the one truncation dropped.
#   A registry that hides its most recent decision behind its oldest is
#   answering the wrong question; retrieval is now open-first, then
#   accepted-with-a-live-risk, then newest-first within each (ADR-0248).
#
#   RETIREMENT -- a `superseded` ADR and a `done` deferral are settled. They
#   still have to be VISIBLE, because a reader who cannot see that a record
#   exists asserts the opposite of what it says, but they must not spend detail
#   budget that a live record needs. They are named in the tail and nowhere
#   else.
#
#   ONE FILL -- the budget is spent round-robin across every path, one record
#   per path per round. The loop this replaced ran file-by-file, so the first
#   path took what it wanted and the sixth file's newest record lost to the
#   first file's oldest.
#
#   DEDUP AND THE LOG -- within one session an unchanged record set is answered
#   with a pointer instead of the whole block, and every failure of that cache
#   means "no dedup", never "no records" and never an error: this runs inside an
#   editing turn, where anything on stderr breaks the edit it annotates.
#
# Every probe runs against a scratch repository under one mktemp -d removed by
# one EXIT trap (ADR-0236): never an array of paths, which a command
# substitution's subshell silently drops.
set -uo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"

REG="$REPO_ROOT/reg.py"
[[ -f "$REG" ]] || { printf 'missing: %s\n' "$REG"; exit 1; }

SANDBOX_ROOT="$(mktemp -d)"
cleanup() {
    rm -rf "$SANDBOX_ROOT"
    return 0
}
trap cleanup EXIT

REPO="$SANDBOX_ROOT/repo"
mkdir -p "$REPO/src"
python3 -B "$REG_CLI" --root "$REPO" init >/dev/null 2>&1 \
    || { printf 'reg init failed\n'; exit 1; }

# The dedup state directory lives inside the sandbox, so the suite can never
# read or write the state of a real editing session and the trap removes it.
export XDG_RUNTIME_DIR="$SANDBOX_ROOT/run"
mkdir -p "$XDG_RUNTIME_DIR"

reg() { python3 -B "$REG_CLI" --root "$REPO" "$@"; }

# `affects` is addressed from the SCRATCH ROOT, never from a cwd inside it: a
# relative glob is resolved against the repository root, and a record written
# from a subdirectory would anchor a path that does not exist.
mk() {  # mk <kind> <title> <disposition> <affects> [extra flags...]
    local kind="$1" title="$2" disp="$3" affects="$4"; shift 4
    reg new --kind "$kind" --title "$title" --disposition "$disp" \
        --affects "$affects" "$@" >/dev/null 2>&1 \
        || { printf 'reg new failed: %s %s\n' "$kind" "$title"; exit 1; }
}

# mkl takes mk's arguments and prints them as a reg_batch line, so a loop piped
# to mk_all makes its records in one interpreter. Returns rather than exits: as
# the end of a pipeline it runs in a subshell, so the caller says `|| exit 1`.
mkl() {
    local kind="$1" title="$2" disp="$3" affects="$4"; shift 4
    reg_line --root "$REPO" new --kind "$kind" --title "$title" --disposition "$disp" \
        --affects "$affects" "$@"
}
mk_all() {
    reg_batch >/dev/null 2>&1 || { printf 'reg new failed in a batch\n'; return 1; }
}

payload() {  # payload <abs-file> [session_id]
    python3 - "$1" "${2-}" "$REPO" <<'PY'
import json, sys
p = {"hook_event_name": "PostToolUse",
     "cwd": sys.argv[3],
     "tool_input": {"file_path": sys.argv[1]}}
if sys.argv[2]:
    p["session_id"] = sys.argv[2]
print(json.dumps(p))
PY
}

# `python3 -c`, never `python3 - <<'PY'`: a heredoc IS stdin, so the here-doc
# form would consume the response this is meant to read and every assertion
# below would compare against an empty string -- passing or failing for a
# reason that has nothing to do with the hook.
ctx() {  # stdin: a hook response (or nothing) -> the additionalContext text
    python3 -c 'import json, sys
raw = sys.stdin.read()
if raw.strip():
    sys.stdout.write(json.loads(raw)["hookSpecificOutput"]["additionalContext"])'
}

run_hook() {  # run_hook <payload-json> [reg args...] -> raw response on stdout
    local pl="$1"; shift
    printf '%s' "$pl" | python3 -B "$REG_CLI" --root "$REPO" hook "$@" 2>/dev/null
}

# ---------------------------------------------------------------------------
# A file with twelve records: eight live, four retired
# ---------------------------------------------------------------------------
printf '\n=== order and retirement ===\n'

printf 'x = 1\n' > "$REPO/src/many.py"
for i in 1 2 3 4 5 6 7 8; do
    mkl assumption "Live assumption $i" accepted 'src/many.py' \
        --reason "kept on purpose $i" --reopen-when "test -f src/many.py"
done | mk_all || exit 1
# The successor both are replaced by must exist: `reg new --superseded-by`
# writes the back-reference onto it (TODO-0430). Anchored elsewhere, so it is
# not one of many.py's twelve.
printf 'y = 1\n' > "$REPO/src/successor.py"
mk decision "The successor" accepted 'src/successor.py'
mk decision "Replaced decision one" superseded 'src/many.py' --superseded-by ADR-0009
mk decision "Replaced decision two" superseded 'src/many.py' --superseded-by ADR-0009
mk deferred "Finished work one" 'done' 'src/many.py' --reopen-when "test -f src/many.py"
mk deferred "Finished work two" 'done' 'src/many.py' --reopen-when "test -f src/many.py"

MANY="$(run_hook "$(payload "$REPO/src/many.py")" --budget 99999 | ctx)"

detailed_ids() {  # the ids of the records rendered in full, in order
    grep -oE '^- (ASMP|ADR|TODO|FLBK|CONS)-[0-9]{4}' <<<"$MANY" | sed 's/^- //'
}

expect_eq "every live record is detailed" "8" \
    "$(detailed_ids | wc -l | tr -d ' ')"
expect_eq "and only assumptions -- no retired record spends detail budget" "8" \
    "$(detailed_ids | grep -c '^ASMP-' | tr -d ' ')"

# Newest first, WITHIN the live group. The old ascending order detailed the
# oldest record first, so on a truncated payload the newest decision -- the one
# most likely to be the reason the file is being edited -- was the first thing
# dropped.
expect_eq "detail is newest first" "ASMP-0008" "$(detailed_ids | head -1)"
expect_eq "and the oldest live record is last" "ASMP-0001" "$(detailed_ids | tail -1)"

# EXISTENCE is not truncatable. A settled record leaves the detail, never the
# output: a reader who cannot see that ADR-0010 exists cannot tell it apart from
# a repository that never decided anything.
expect_pass "the tail counts the retired records" \
    grep -qE '^4 retired:' <<<"$MANY"
for id in ADR-0010 ADR-0011 TODO-0012 TODO-0013; do
    expect_pass "the tail names $id with its disposition" \
        grep -qE "${id}\[(superseded|done)\]" <<<"$MANY"
done
expect_pass "no retired record is detailed" \
    bash -c '! grep -qE "^- (ADR|TODO)-" <<<"$1"' _ "$MANY"

# `query --file` is the EXPLICIT read: the reader asked for this file, so
# nothing is retired out of it. Retirement is a budget policy for unbidden
# retrieval, not a claim that the record stopped governing the file.
QOUT="$(reg query --file src/many.py 2>/dev/null)"
expect_eq "query --file still reports all twelve" "12" \
    "$(grep -cE '^(ASMP|ADR|TODO)-[0-9]{4} ' <<<"$QOUT" | tr -d ' ')"

# ---------------------------------------------------------------------------
# Open outranks a live risk, which outranks everything else
# ---------------------------------------------------------------------------
printf '\n=== open first, then live risk ===\n'

printf 'y = 1\n' > "$REPO/src/order.py"
mk assumption "Accepted, still a live risk" accepted 'src/order.py' \
    --reason "measured" --reopen-when "test -f src/order.py"
mk fallback "Guarded, nothing to decide" guarded 'src/order.py'
mk deferred "Still open, nobody on it" open 'src/order.py'

ORDER="$(run_hook "$(payload "$REPO/src/order.py")" --budget 99999 | ctx \
         | grep -oE '^- (ASMP|ADR|TODO|FLBK)-[0-9]{4}' | sed 's/^- //' | tr '\n' ' ')"
expect_eq "open, then the live risk, then the rest" "TODO-0016 ASMP-0014 FLBK-0015 " "$ORDER"

# ---------------------------------------------------------------------------
# One fill, one cap: round-robin across every path in the payload
# ---------------------------------------------------------------------------
printf '\n=== one budget, filled round-robin ===\n'

# Eight files, six records each. The old loop ran FILE BY FILE against a shared
# budget, so the first path took everything it wanted and the last paths were
# left on their floor -- a distribution of [6,6,6,5,3,3,3,3] where the sixth
# file's newest record lost to the first file's oldest. Round-robin makes the
# comparison the right one: every path's Nth record competes with every other
# path's Nth, never with its own N+1.
for f in a b c d e f g h; do printf 'x = 1\n' > "$REPO/src/$f.py"; done
for f in a b c d e f g h; do
    for i in 1 2 3 4 5 6; do
        mkl assumption "Filler $f number $i" accepted "src/$f.py" \
            --reason "kept on purpose" --reopen-when "test -f src/$f.py"
    done
done | mk_all || exit 1

MULTI_PROMPT='{"hook_event_name":"UserPromptSubmit","prompt":"look at src/a.py src/b.py src/c.py src/d.py src/e.py src/f.py src/g.py src/h.py"}'

# Exactly the accounting `_render_record` charges against hook_budget: every
# rendered piece, and nothing else. Headers, both tails and the closing sentence
# are emitted PAST the cap on purpose -- a budget that can hide the existence of
# a governing record is mis-specified -- so charging them here would assert the
# opposite of the design.
detail_bytes() {  # stdin: additionalContext -> bytes charged against the budget
    python3 -c '
import re, sys
total, pieces = 0, 0
for ln in sys.stdin.read().split("\n"):
    if (not ln
            or ln.startswith("Registry records governing ")
            or ln.startswith("- ... ")
            or ln.startswith("    read any with: ")
            or ln.startswith("These are recorded decisions")
            or ln.startswith("External tools invoked in ")
            or re.match(r"^\d+ retired: ", ln)):
        continue
    if re.match(r"^- [A-Z]+-\d+", ln):
        pieces += 1
    total += len(ln) + 1
# One newline per piece is a JOIN, not a terminator: len("\n".join(lines)).
print(total - pieces)'
}

per_path_counts() {  # stdin: additionalContext -> one detailed-record count per block
    python3 -c '
import re, sys
counts = []
for ln in sys.stdin.read().split("\n"):
    if ln.startswith("Registry records governing "):
        counts.append(0)
    elif counts and re.match(r"^- [A-Z]+-\d+", ln):
        counts[-1] += 1
print(" ".join(str(c) for c in counts))'
}

BIG="$(run_hook "$MULTI_PROMPT" | ctx)"
expect_eq "all eight files are in the payload" "8" \
    "$(grep -c '^Registry records governing ' <<<"$BIG" | tr -d ' ')"
BIG_BYTES="$(printf '%s' "$BIG" | detail_bytes)"
expect_pass "the shared budget is a real cap on the detail it governs" \
    bash -c '[[ "$1" -le 4000 ]]' _ "$BIG_BYTES"
# Not vacuous: the fixture holds 48 records, far more detail than 4000 bytes
# buys, so a cap that never fired would fail the line above rather than pass it
# for want of anything to truncate.
expect_pass "and the fixture really overflows it" \
    bash -c '[[ "$1" -gt 3000 ]]' _ "$BIG_BYTES"

BIG_COUNTS="$(printf '%s' "$BIG" | per_path_counts)"
# ROUND-ROBIN, stated as the property that distinguishes it: no path may be a
# whole record ahead of another. The old file-by-file loop produced a spread of
# three on this exact fixture.
expect_pass "no path is more than one record ahead of any other" \
    bash -c 'set -- $1; mn=$1; mx=$1; for n; do (( n < mn )) && mn=$n; (( n > mx )) && mx=$n; done; (( mx - mn <= 1 ))' _ "$BIG_COUNTS"
expect_pass "and every path still contributes at least one record" \
    bash -c 'set -- $1; for n; do (( n >= 1 )) || exit 1; done' _ "$BIG_COUNTS"

# `hook_min_per_file` counts ROUNDS, and one round is one record for EVERY path.
# Read as "records per file" -- what it used to mean -- a one-byte budget would
# deliver three per path here, twenty-four records for a cap of one byte.
TIGHT="$(run_hook "$MULTI_PROMPT" --budget 1 | ctx)"
expect_eq "a one-byte budget delivers exactly the one guaranteed round" "8" \
    "$(grep -cE '^- [A-Z]+-[0-9]{4}' <<<"$TIGHT" | tr -d ' ')"
expect_eq "one record per path, not three on the first" "1 1 1 1 1 1 1 1" \
    "$(printf '%s' "$TIGHT" | per_path_counts)"
expect_pass "and the rest are still named, per path" \
    bash -c '[[ "$(grep -c "^- \.\.\. 5 more, NOT detailed" <<<"$1")" == "8" ]]' _ "$TIGHT"

# ---------------------------------------------------------------------------
# Per-session dedup
# ---------------------------------------------------------------------------
printf '\n=== the same records are not re-injected within a session ===\n'

# The hook fires on EVERY Edit, so editing one file three times in a row
# re-injects the same block three times. Those bytes compete with the rest of
# the turn, and a repeated block reads as new emphasis rather than as a repeat.
SESSION_A="dedup-session-a"

FIRST="$(run_hook "$(payload "$REPO/src/a.py" "$SESSION_A")")"
SECOND="$(run_hook "$(payload "$REPO/src/a.py" "$SESSION_A")")"

expect_pass "the first invocation of a session says everything" \
    bash -c '(( ${#1} > 400 ))' _ "$FIRST"
expect_pass "the second, on an unchanged record set, is under 200 bytes" \
    bash -c '(( ${#1} < 200 ))' _ "$SECOND"
# NOT silence. The header is what tells the reader the file IS governed; an
# empty response is indistinguishable from a file no record touches, and that
# is the failure every tail in this file exists to prevent.
expect_pass "it still names the file" \
    grep -q 'Registry records governing src/a.py' <<<"$SECOND"
expect_pass "and says why it is short, with the command that re-reads it" \
    grep -q 'unchanged since last edit; reg query --file src/a.py to re-read' <<<"$SECOND"

expect_pass "a different session starts from nothing" \
    bash -c '(( ${#1} > 400 ))' _ "$(run_hook "$(payload "$REPO/src/a.py" "dedup-session-b")")"

expect_pass "REG_HOOK_NO_DEDUP=1 disables it" \
    bash -c '(( ${#1} > 400 ))' _ \
    "$(printf '%s' "$(payload "$REPO/src/a.py" "$SESSION_A")" \
       | REG_HOOK_NO_DEDUP=1 python3 -B "$REG_CLI" --root "$REPO" hook 2>/dev/null)"

# The state is keyed on the ID SET, so a new record about the file is the one
# thing that must always get through -- a dedup that could hide a record just
# written is worse than no dedup at all.
mk assumption "A ninth thing about a.py" accepted 'src/a.py' \
    --reason "kept on purpose" --reopen-when "test -f src/a.py"
expect_pass "a new record on the path makes the session speak again" \
    bash -c '(( ${#1} > 400 ))' _ "$(run_hook "$(payload "$REPO/src/a.py" "$SESSION_A")")"

# No session, no state to key on. Two identical payloads must both be answered
# in full rather than collapsing into one shared bucket.
NOSESS_1="$(run_hook "$(payload "$REPO/src/b.py")")"
NOSESS_2="$(run_hook "$(payload "$REPO/src/b.py")")"
expect_eq "a payload with no session_id is never deduped" "$NOSESS_1" "$NOSESS_2"
expect_pass "and it is not the empty string either" \
    bash -c '(( ${#1} > 400 ))' _ "$NOSESS_1"

# An unwritable state directory means NO DEDUP, never an error: this runs inside
# an editing turn, where anything on stderr or a non-zero exit breaks the edit
# the hook exists to annotate. A regular FILE where the directory should be
# fails for root as well, which a chmod 500 would not.
printf 'not a directory\n' > "$SANDBOX_ROOT/notadir"
bad_state_hook() {
    printf '%s' "$(payload "$REPO/src/c.py" "dedup-session-c")" \
        | XDG_RUNTIME_DIR="$SANDBOX_ROOT/notadir" TMPDIR="$SANDBOX_ROOT/notadir" \
          python3 -B "$REG_CLI" --root "$REPO" hook 2>/dev/null
}
BAD_1="$(bad_state_hook)"
BAD_2="$(bad_state_hook)"
expect_eq "an unusable state directory means no dedup, not a shorter answer" \
    "$BAD_1" "$BAD_2"
expect_pass "and it is a full answer, not an empty one" \
    bash -c '(( ${#1} > 400 ))' _ "$BAD_1"
# A TRUNCATED PATH IS NOT REMEMBERED AS DELIVERED. The signature covers every
# record on the path, so storing it after a partial delivery would make the next
# invocation answer "unchanged" for records the session never saw -- and they
# would then be unreachable through the hook for the rest of it. This is not an
# exotic case: at the default budget an eight-file prompt overflows by
# construction, so every one of those files would be sealed off after the first
# turn. What IS remembered is which ids were detailed, so the next call fills
# from the withheld ones and names the shown one in the tail (see the rotation
# section at the end of this file).
printf 'v = 1\n' > "$REPO/src/trunc.py"
for i in 1 2 3 4 5 6; do
    mkl assumption "Truncation filler $i" accepted 'src/trunc.py' \
        --reason "kept on purpose" --reopen-when "test -f src/trunc.py"
done | mk_all || exit 1
SESSION_T="truncation-session"
T1="$(run_hook "$(payload "$REPO/src/trunc.py" "$SESSION_T")" --budget 1 | ctx)"
expect_eq "a tight first call details only the guaranteed round" "1" \
    "$(grep -cE '^- ASMP-' <<<"$T1" | tr -d ' ')"
T2="$(run_hook "$(payload "$REPO/src/trunc.py" "$SESSION_T")" --budget 99999 | ctx)"
expect_eq "the next call delivers the five records the budget withheld, not the shown one again" "5" \
    "$(grep -cE '^- ASMP-' <<<"$T2" | tr -d ' ')"
expect_pass "and names the one already shown in its tail" \
    grep -q '^- \.\.\. 1 more, NOT detailed' <<<"$T2"
expect_fail "it is not a pointer at records that were never shown" \
    grep -q 'unchanged since last edit' <<<"$T2"
T3="$(run_hook "$(payload "$REPO/src/trunc.py" "$SESSION_T")" --budget 99999 | ctx)"
expect_pass "and once the set HAS been shown whole, the pointer is right" \
    grep -q 'unchanged since last edit' <<<"$T3"

# The state directory is CHECKED, not assumed. `exist_ok=True` accepts one this
# process did not create and ignores the mode it asked for, and the TMPDIR
# fallback lands in a shared namespace -- so a world-writable `reg-hook` left by
# another user could decide that a path is "unchanged" and suppress a block this
# session never saw.
LOOSE="$SANDBOX_ROOT/loose"
mkdir -p "$LOOSE/reg-hook"
chmod 0777 "$LOOSE/reg-hook"
loose_hook() {
    printf '%s' "$(payload "$REPO/src/order.py" "loose-session")" \
        | XDG_RUNTIME_DIR="$LOOSE" TMPDIR="$LOOSE" \
          python3 -B "$REG_CLI" --root "$REPO" hook 2>/dev/null
}
LOOSE_1="$(loose_hook)"
LOOSE_2="$(loose_hook)"
expect_eq "a group- or other-accessible state directory means no dedup" \
    "$LOOSE_1" "$LOOSE_2"
expect_pass "and both answers are the full block" \
    bash -c '(( ${#1} > 400 ))' _ "$LOOSE_2"
expect_eq "nothing is written into a directory this process does not own" "" \
    "$(ls -A "$LOOSE/reg-hook")"

expect_pass "the hook still exits 0 with an unusable state directory" \
    bash -c 'printf "%s" "$1" | XDG_RUNTIME_DIR="$2" TMPDIR="$2" python3 -B "$3" --root "$4" hook >/dev/null 2>&1' \
    _ "$(payload "$REPO/src/c.py" "dedup-session-c")" "$SANDBOX_ROOT/notadir" "$REG" "$REPO"

# ---------------------------------------------------------------------------
# The opt-in retrieval log
# ---------------------------------------------------------------------------
printf '\n=== REG_HOOK_LOG ===\n'

LOG="$SANDBOX_ROOT/hook.log"
expect_fail "the log is off unless REG_HOOK_LOG names a file" test -e "$LOG"

log_hook() {  # log_hook <session> [reg args...]
    local sess="$1"; shift
    printf '%s' "$(payload "$REPO/src/d.py" "$sess")" \
        | REG_HOOK_LOG="$LOG" python3 -B "$REG_CLI" --root "$REPO" hook "$@" >/dev/null 2>&1
}
log_hook log-session-1 --budget 1
expect_eq "one TSV line per invocation" "1" "$(wc -l < "$LOG" | tr -d ' ')"
expect_eq "seven columns" "7" "$(awk -F'\t' 'NR==1{print NF}' "$LOG")"
expect_eq "column 2 is the session" "log-session-1" "$(awk -F'\t' 'NR==1{print $2}' "$LOG")"
expect_eq "column 3 is the event"   "PostToolUse"   "$(awk -F'\t' 'NR==1{print $3}' "$LOG")"
expect_eq "column 4 is the path"    "src/d.py"      "$(awk -F'\t' 'NR==1{print $4}' "$LOG")"
# ids_shown and ids_tail are the point of the log: what the budget bought and
# what it withheld, per invocation. A one-byte budget details one record of six.
expect_eq "column 5 names the one record that was detailed" "1" \
    "$(awk -F'\t' 'NR==1{print $5}' "$LOG" | tr ',' '\n' | grep -c '^ASMP-')"
expect_eq "column 6 names the five it withheld" "5" \
    "$(awk -F'\t' 'NR==1{print $6}' "$LOG" | tr ',' '\n' | grep -c '^ASMP-')"
expect_pass "column 7 is a byte count" \
    bash -c '[[ "$1" =~ ^[0-9]+$ ]] && (( $1 > 0 ))' _ "$(awk -F'\t' 'NR==1{print $7}' "$LOG")"
# An empty cell would shift every column after it for a reader splitting on tab.
#
# awk, not `grep -qP`: PCRE is a BUILD option, and on a grep without it the
# pattern is rejected with exit 2 -- which expect_fail reads as the expected
# failure, so the assertion passed while checking nothing. awk's -F is portable
# and the check is now POSITIVE (seven fields, none empty) rather than the
# absence of a pattern, so an empty FIRST or LAST cell is caught too; the old
# regex only saw an interior `\t\t` or a trailing tab.
expect_pass "every line has seven non-empty columns" \
    awk -F'\t' '{ if (NF != 7) bad = 1
                  for (i = 1; i <= NF; i++) if ($i == "") bad = 1 }
                END { exit bad + 0 }' "$LOG"

log_hook log-session-2
expect_eq "a second invocation appends rather than replacing" "2" \
    "$(wc -l < "$LOG" | tr -d ' ')"
expect_eq "and a generous budget withholds nothing" "-" \
    "$(awk -F'\t' 'NR==2{print $6}' "$LOG")"

# A SILENT run is logged too, with zero bytes. An audit that only sees the
# invocations which produced output cannot tell "this file is ungoverned" from
# "the hook never fired on it", and those need opposite responses.
printf 'q = 1\n' > "$REPO/src/ungoverned.py"
printf '%s' "$(payload "$REPO/src/ungoverned.py" "log-session-3")" \
    | REG_HOOK_LOG="$LOG" python3 -B "$REG_CLI" --root "$REPO" hook >/dev/null 2>&1
expect_eq "a path with no records is still one line" "3" "$(wc -l < "$LOG" | tr -d ' ')"
expect_eq "with no ids shown" "-" "$(awk -F'\t' 'NR==3{print $5}' "$LOG")"
expect_eq "and zero bytes"    "0" "$(awk -F'\t' 'NR==3{print $7}' "$LOG")"

# ---------------------------------------------------------------------------
# A file whose every record is retired
# ---------------------------------------------------------------------------
printf '\n=== nothing live, everything settled ===\n'

printf 'w = 1\n' > "$REPO/src/settled.py"
mk deferred "Settled work" 'done' 'src/settled.py' --reopen-when "test -f src/settled.py"
mk decision "Settled decision" superseded 'src/settled.py' --superseded-by ADR-0009

SETTLED="$(run_hook "$(payload "$REPO/src/settled.py")" | ctx)"
# The whole point of the tail: with nothing to detail, the block is the header
# and the retired line. Emitting nothing at all would say the file is
# ungoverned, which is the one thing it is not.
expect_pass "the file is still named" \
    grep -q '^Registry records governing src/settled.py:$' <<<"$SETTLED"
expect_pass "and both settled records are named with their dispositions" \
    grep -qE '^2 retired: .*\[(done|superseded)\].*\[(done|superseded)\]$' <<<"$SETTLED"
expect_fail "nothing is detailed" grep -qE '^- [A-Z]+-[0-9]{4}' <<<"$SETTLED"

# ---------------------------------------------------------------------------
# A truncated path rotates within a session
# ---------------------------------------------------------------------------
printf '\n=== a truncated path rotates: the next edit details what the last withheld ===\n'

# src/many.py has eight live records. At --budget 1 the floor round delivers
# exactly one per edit, so the sequence of first-detailed ids IS the rotation.
# Before this, every call re-detailed ASMP-0008 and the other seven were only
# ever names in the tail, for the whole session.
SESSION_R="rotate-session"
first_detailed() { grep -oE '^- (ASMP|ADR|TODO|FLBK|CONS)-[0-9]{4}' <<<"$1" | sed 's/^- //' | head -1; }
R1="$(run_hook "$(payload "$REPO/src/many.py" "$SESSION_R")" --budget 1 | ctx)"
R2="$(run_hook "$(payload "$REPO/src/many.py" "$SESSION_R")" --budget 1 | ctx)"
R3="$(run_hook "$(payload "$REPO/src/many.py" "$SESSION_R")" --budget 1 | ctx)"
expect_eq "rotation: the first edit details the newest record" "ASMP-0008" "$(first_detailed "$R1")"
expect_eq "rotation: the second edit details the next one, not the same again" "ASMP-0007" "$(first_detailed "$R2")"
expect_eq "rotation: and the third the one after that" "ASMP-0006" "$(first_detailed "$R3")"
expect_pass "rotation: the tail still names what is withheld" \
    grep -q '^- \.\.\. 7 more, NOT detailed' <<<"$R2"
expect_pass "rotation: and the hint says the next edit details the rest" \
    grep -q 'read any with: reg query --file src/many.py; the next edit of this file details the rest' <<<"$R2"
# Four more edits reach the oldest record. That eighth response still carries
# a tail -- seven records withheld THIS time -- but every one of them has been
# detailed earlier, and the hint says exactly that instead of promising more.
for _ in 4 5 6 7; do run_hook "$(payload "$REPO/src/many.py" "$SESSION_R")" --budget 1 >/dev/null; done
R8="$(run_hook "$(payload "$REPO/src/many.py" "$SESSION_R")" --budget 1 | ctx)"
expect_eq "rotation: the eighth edit details the oldest live record" "ASMP-0001" "$(first_detailed "$R8")"
expect_pass "rotation: ... and its hint says the rest were detailed earlier this session" \
    grep -q 'all of these were detailed earlier this session' <<<"$R8"
R9="$(run_hook "$(payload "$REPO/src/many.py" "$SESSION_R")" --budget 1 | ctx)"
expect_pass "rotation: once every live record has been detailed the path is unchanged" \
    grep -q 'unchanged since last edit; reg query --file src/many.py to re-read' <<<"$R9"
# A record added after that leads, and the seen ones follow it rather than
# being re-detailed first.
mk assumption "Live assumption 9, added late" accepted 'src/many.py' \
    --reason "kept on purpose 9" --reopen-when "test -f src/many.py"
R10="$(run_hook "$(payload "$REPO/src/many.py" "$SESSION_R")" --budget 1 | ctx)"
expect_pass "rotation: a record added later is the first thing detailed" \
    bash -c 'grep -m1 "^- " <<<"$1" | grep -q "Live assumption 9, added late"' _ "$R10"
# No session, no rotation -- and no promise of one in the hint.
N1="$(run_hook "$(payload "$REPO/src/many.py")" --budget 1 | ctx)"
N2="$(run_hook "$(payload "$REPO/src/many.py")" --budget 1 | ctx)"
expect_eq "rotation: without a session every call details the same newest record" \
    "$(first_detailed "$N1")" "$(first_detailed "$N2")"
expect_pass "rotation: ... and the hint names only the explicit read" \
    bash -c '! grep -q "next edit of this file" <<<"$1"' _ "$N1"
expect_pass "rotation: ... which is still there" \
    grep -q 'read any with: reg query --file src/many.py' <<<"$N1"

printf '\n=== a hook that fails says so ===\n'
# A tab in .reg/config is a FrontmatterError at Store() construction -- a real
# fault a stranger can make by hand -- and it used to come out as exit 0 with
# no output, exactly like "no record governs this file".
mkdir -p "$REPO/src"; printf 'z = 1\n' > "$REPO/src/fault.py"
mk fallback 'governs fault.py' unreviewed 'src/fault.py'
cp "$REPO/.reg/config" "$SANDBOX_ROOT/config.good"
printf 'hook_budget:\t4000\n' >> "$REPO/.reg/config"
out="$(payload "$REPO/src/fault.py" fault-session | reg hook; echo "rc=$?")"
expect_pass "exit stays 0"                      grep -q 'rc=0' <<<"$out"
expect_pass "the failure is named"              grep -q 'reg hook failed (FrontmatterError' <<<"$out"
expect_pass "the reader is told what to run"    grep -q 'reg query --file' <<<"$out"
expect_pass "it names the edited file"          grep -q 'src/fault.py' <<<"$out"
expect_pass "the traceback is logged"           test -s "$XDG_RUNTIME_DIR/reg-hook/errors.log"
expect_pass "the log names the exception"       grep -q 'FrontmatterError' "$XDG_RUNTIME_DIR/reg-hook/errors.log"
cp "$SANDBOX_ROOT/config.good" "$REPO/.reg/config"
out="$(payload "$REPO/src/fault.py" fault-session-2 | reg hook)"
expect_pass "a healthy hook still delivers"     grep -q 'governs fault.py' <<<"$out"
expect_fail "a healthy hook does not cry wolf"  grep -q 'reg hook failed' <<<"$out"

printf '\n=== a prompt naming many files is capped ===\n'
prompt_payload() {  # prompt_payload <text> [session]
    python3 - "$1" "${2-}" "$REPO" <<'PY'
import json, sys
p = {"hook_event_name": "UserPromptSubmit", "cwd": sys.argv[3], "prompt": sys.argv[1]}
if sys.argv[2]:
    p["session_id"] = sys.argv[2]
print(json.dumps(p))
PY
}
many=""
for i in 1 2 3 4 5 6 7 8 9 10; do
    printf 'v = %s\n' "$i" > "$REPO/src/many$i.py"
    many="$many src/many$i.py"
done
for i in 1 2 3 4 5 6 7 8 9 10; do
    mkl assumption "assumption on many$i" accepted "src/many$i.py" \
        --reason "r$i" --reopen-when "never$i"
done | mk_all || exit 1
cp "$REPO/.reg/config" "$SANDBOX_ROOT/config.cap"
out="$(prompt_payload "please touch$many" | REG_HOOK_NO_DEDUP=1 reg hook | ctx)"
expect_eq "eight paths are looked up by default" "8" \
    "$(grep -c '^Registry records governing' <<<"$out")"
expect_pass "the dropped count is stated"      grep -q '2 more file(s) named in the prompt were not looked up' <<<"$out"
# NAMED, not merely counted: a count tells the reader that something was
# withheld without telling them whether it was the file they are about to
# change, which is the only question the tail is there to answer.
expect_pass "the tail names the dropped files, in prompt order" \
    grep -qF 'is 8): src/many9.py, src/many10.py;' <<<"$out"
expect_pass "the first-named file is kept"     grep -q 'governing src/many1.py' <<<"$out"
expect_fail "the tenth-named file is dropped"  grep -q 'governing src/many10.py' <<<"$out"
printf 'hook_max_paths: 3\n' >> "$REPO/.reg/config"
out="$(prompt_payload "please touch$many" | REG_HOOK_NO_DEDUP=1 reg hook | ctx)"
expect_eq "the key lowers the cap" "3" "$(grep -c '^Registry records governing' <<<"$out")"
expect_pass "seven dropped, said so"           grep -q '7 more file(s)' <<<"$out"
cp "$SANDBOX_ROOT/config.cap" "$REPO/.reg/config"
printf 'hook_max_paths: 0\n' >> "$REPO/.reg/config"
out="$(prompt_payload "please touch$many" | REG_HOOK_NO_DEDUP=1 reg hook | ctx)"
expect_eq "zero means unlimited" "10" "$(grep -c '^Registry records governing' <<<"$out")"
expect_fail "nothing dropped, nothing said"    grep -q 'more file(s)' <<<"$out"
cp "$SANDBOX_ROOT/config.cap" "$REPO/.reg/config"
out="$(payload "$REPO/src/many10.py" | REG_HOOK_NO_DEDUP=1 reg hook | ctx)"
expect_pass "PostToolUse is never capped"      grep -q 'governing src/many10.py' <<<"$out"

# The tail is a pointer, not a decision, so a session that keeps naming the
# same twelve files hears it once. Before this it was appended to every single
# prompt of the session -- the one block nothing rotated or deduped.
DROP_S=drop-session
out="$(prompt_payload "please touch$many" $DROP_S | reg hook | ctx)"
expect_pass "with a session the drop tail is stated"   grep -q 'more file(s)' <<<"$out"
out="$(prompt_payload "please touch$many" $DROP_S | reg hook | ctx)"
expect_fail "the same drop set is not repeated"        grep -q 'more file(s)' <<<"$out"
rev=""
for i in 10 9 8 7 6 5 4 3 2 1; do rev="$rev src/many$i.py"; done
out="$(prompt_payload "please touch$rev" $DROP_S | reg hook | ctx)"
expect_pass "a different drop set is stated"           grep -q 'more file(s)' <<<"$out"
expect_pass "and it names the newly dropped files"     grep -qF 'src/many2.py, src/many1.py;' <<<"$out"

printf '\n=== an edited record is delivered again ===\n'
# The dedup used to hash record IDS ONLY, so correcting a `reason` mid-session
# left the reader holding the text from before the fix -- with the hook saying
# "unchanged since last edit" about a record that had changed. The signature
# and the rotation state now carry `id@stamp`, so an edit re-delivers exactly
# the path that changed and nothing else.
printf 'w = 1\n' > "$REPO/src/edited.py"
mk fallback 'the record that gets edited' unreviewed 'src/edited.py'
edited="$(ls "$REPO"/docs/registry/FLBK-*-the-record-that-gets-edited.md)"
S=edit-session
out1="$(payload "$REPO/src/edited.py" $S | reg hook | ctx)"
expect_pass "first edit details the record"      grep -q 'the record that gets edited' <<<"$out1"
out2="$(payload "$REPO/src/edited.py" $S | reg hook | ctx)"
expect_pass "second edit, nothing changed: deduped" grep -q 'unchanged since last edit' <<<"$out2"
printf '\nA sentence added after the first delivery.\n' >> "$edited"
out3="$(payload "$REPO/src/edited.py" $S | reg hook | ctx)"
expect_fail "an edited record is not 'unchanged'"  grep -q 'unchanged since last edit' <<<"$out3"
expect_pass "it is detailed again"                 grep -q 'the record that gets edited' <<<"$out3"
out4="$(payload "$REPO/src/edited.py" $S | reg hook | ctx)"
expect_pass "and deduped again afterwards"         grep -q 'unchanged since last edit' <<<"$out4"


printf '\n=== a check is never injected ===\n'
# The retrieval budget pays for the CLAIM, never for the command that decides
# it: `check` is run only by `reg verify`, by a person who asked for it, so
# shipping its text on every prompt would spend the shared budget on something
# the reader of an editing turn cannot act on.
printf 'v = 1\n' > "$REPO/src/checked.py"
mk decision 'the record that carries a check' accepted 'src/checked.py' \
    --reason 'kept on purpose' --reopen-when 'The bare-token count stops being 127.' \
    --check 'test -f sentinelcheckpath'
CHK="$(run_hook "$(payload "$REPO/src/checked.py")" --budget 99999 | ctx)"
expect_pass "the falsifier is injected" \
    grep -q 'reopens if: The bare-token count stops being 127.' <<<"$CHK"
expect_pass "the check is not" \
    bash -c '[[ "$1" != *sentinelcheckpath* ]]' _ "$CHK"

test_summary
