#!/usr/bin/env bash
# Description: Root resolution for the `reg` CLI -- one policy, applied once.
#
# `reg` decided which tree it was operating on in five different places, and
# they did not agree. `--root ""` was refused by the shared helper but accepted
# by `init` and by `scan`, both of which fell through to "whatever repository
# the cwd is in" -- the exact shape that once wrote a suite's fixture tools into
# THIS repo's .reg/tools. And the upward search preferred an ancestor
# `.reg/config` over the nearest `.git`, so a nested checkout without its own
# config was silently captured by its parent's registry: a record written in the
# child landed in the parent, where nothing in the child would ever find it.
#
# Every probe here runs with its cwd inside a scratch git repository that has NO
# registry, and the suite snapshots that repository's files across the whole
# refusal block. That is the assertion the exit codes cannot make on their own:
# a refusal that still wrote something is not a refusal, and running the probes
# from the real repository -- as the first version of this idea did -- means the
# evidence of a regression is damage to the checkout under test.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"

REG="$REPO_ROOT/reg.py"
[[ -f "$REG" ]] || { printf 'missing: %s\n' "$REG"; exit 1; }

# One parent directory, removed as a unit -- never an array of paths (ADR-0236).
# `mktemp -d` inside a command substitution runs in a subshell, so anything a
# helper REGISTERS there dies with the subshell and the trap removes nothing;
# rooting every sandbox under one directory removes that class rather than one
# instance.
SANDBOX_ROOT="$(mktemp -d)"
cleanup() {
    rm -rf "$SANDBOX_ROOT"
    return 0
}
trap cleanup EXIT

git_repo() {   # git_repo <dir> -- a real repository; an empty .git is not one
    mkdir -p "$1"
    git -C "$1" init -q
}

# The witness: a git repository with source but NO registry. Every refusal probe
# runs from here, so a root policy that leaks through to "the cwd's repository"
# leaves a trace this suite can see -- an initialised .reg/config, a record file
# -- instead of leaving it in the checkout under test.
WITNESS="$SANDBOX_ROOT/witness"
git_repo "$WITNESS"
mkdir -p "$WITNESS/src"
printf 'x = 1\n' > "$WITNESS/src/loaders.py"

witness_files() {
    ( cd "$WITNESS" && find . -path ./.git -prune -o -type f -print | sort )
}
WITNESS_BEFORE="$(witness_files)"

HOOK_PAYLOAD='{"hook_event_name":"PostToolUse","tool_input":{"file_path":"src/loaders.py"}}'

rp_code() {   # rp_code <root> <args...> -> exit status, run from the witness
    local d="$1"; shift
    ( cd "$WITNESS" && timeout 30 python3 -B "$REG_CLI" --root "$d" "$@" ) >/dev/null 2>&1
    printf '%s' "$?"
}

rp_err() {    # rp_err <root> <args...> -> stderr of the same run
    local d="$1"; shift
    local err
    # Captured inside the function: the bare `cmd 2>&1 >/dev/null` form is
    # SC2069 at statement level.
    err="$( cd "$WITNESS" && timeout 30 python3 -B "$REG_CLI" --root "$d" "$@" 2>&1 >/dev/null )"
    printf '%s' "$err"
}

rp_hook_code() {   # rp_hook_code <root> -> exit status of `reg hook`
    local d="$1"
    ( cd "$WITNESS" && printf '%s' "$HOOK_PAYLOAD" \
        | timeout 30 python3 -B "$REG_CLI" --root "$d" hook ) >/dev/null 2>&1
    printf '%s' "$?"
}

rp_hook_out() {    # rp_hook_out <root> -> stdout AND stderr together
    local d="$1"
    ( cd "$WITNESS" && printf '%s' "$HOOK_PAYLOAD" \
        | timeout 30 python3 -B "$REG_CLI" --root "$d" hook 2>&1 )
}

# The eight command spellings the root policy has to answer identically. `tool
# list` is here rather than a bare `tool` because the tool subcommands each
# carried their own inline copy of the resolution and printed a different
# refusal for the same fault.
new_args=(new --kind decision --title 'Probe' --affects 'src/*.py' --disposition accepted)

printf '\n== an empty --root is a usage error for every command ==\n'

# `""` and an absent flag are distinguishable -- argparse gives None for absent
# and "" for `--root ""` -- and only the second is a caller bug. Treating them
# as the same thing is how a script whose sandbox variable came out empty ran
# against whatever repository its cwd happened to sit in.
for spec in "init" "new" "query --file src/loaders.py" "show 0001" "scan" "lint" "tool list"; do
    read -r -a argv <<< "$spec"
    [[ "${argv[0]}" == "new" ]] && argv=("${new_args[@]}")
    expect_eq "empty --root: '${spec}' exits 2 (usage), not a repo lookup" \
        "2" "$(rp_code "" "${argv[@]}")"
    expect_pass "empty --root: '${spec}' names the flag, not a missing checkout" \
        grep -q -- '--root was given an empty path' <<<"$(rp_err "" "${argv[@]}")"
done

# `hook` is the deliberate exception, and it is the one command that must not
# print. It runs inside a Claude PostToolUse/UserPromptSubmit turn, where a
# non-zero exit or a stray line on stderr breaks the edit it was supposed to
# annotate -- a registry that says nothing is better than one that does that.
expect_eq "empty --root: hook exits 0 rather than refusing" \
    "0" "$(rp_hook_code "")"
expect_eq "empty --root: ... and says nothing at all" \
    "" "$(rp_hook_out "")"

printf '\n== a --root that is not a repository is refused ==\n'

# An existing directory that is neither a checkout nor a registry. An explicit
# --root is AUTHORITATIVE: it is documented as "repository root", so a caller
# who names one and silently gets a different tree has been given a wrong
# answer, not a convenience.
PLAIN="$SANDBOX_ROOT/plain"
mkdir -p "$PLAIN"

for spec in "new" "query --file src/loaders.py" "show 0001" "scan" "lint" "tool list"; do
    read -r -a argv <<< "$spec"
    [[ "${argv[0]}" == "new" ]] && argv=("${new_args[@]}")
    expect_eq "non-repo --root: '${spec}' exits 3 (no repository)" \
        "3" "$(rp_code "$PLAIN" "${argv[@]}")"
    expect_pass "non-repo --root: '${spec}' names the path that was refused" \
        grep -qF "$PLAIN" <<<"$(rp_err "$PLAIN" "${argv[@]}")"
done

expect_eq "non-repo --root: hook exits 0 rather than refusing" \
    "0" "$(rp_hook_code "$PLAIN")"
expect_eq "non-repo --root: ... and says nothing at all" \
    "" "$(rp_hook_out "$PLAIN")"

# `init` is the command whose whole job is to turn a directory into a registry,
# so an existing non-repo directory is its NORMAL argument, not an error. It is
# the one command that must succeed here.
expect_eq "non-repo --root: init succeeds -- that is what init is for" \
    "0" "$(rp_code "$PLAIN" init)"
expect_pass "non-repo --root: ... and writes the config into the named directory" \
    test -f "$PLAIN/.reg/config"

# ... but it creates nothing ABOVE that directory. `init` does not mkdir its own
# root: a typo'd path would otherwise materialise a registry nobody asked for,
# in a directory nobody will look in again.
MISSING="$SANDBOX_ROOT/nope/deeper"
expect_eq "missing --root: init refuses rather than creating the tree" \
    "2" "$(rp_code "$MISSING" init)"
expect_fail "missing --root: ... and the directory still does not exist" \
    test -d "$MISSING"
expect_eq "missing --root: a reading command reports no repository" \
    "3" "$(rp_code "$MISSING" lint)"

printf '\n== a refusal wrote nothing into the cwd repository ==\n'

# The assertion the exit codes cannot make. A refusal that still touched the
# tree is not a refusal, and the witness has no registry of its own, so any
# .reg/config or record file here came from a fall-through.
expect_eq "no refusal above leaked a write into the cwd's repository" \
    "$WITNESS_BEFORE" "$(witness_files)"

printf '\n== the nearest git root bounds the upward search ==\n'

# parent holds a registry; child is a checkout of its own with no config. The
# old walk returned the first ancestor with `.reg/config` and only fell back to
# `.git`, so it returned PARENT -- the child's records were read from, and
# written into, a registry the child cannot see.
NEST="$SANDBOX_ROOT/nest"
git_repo "$NEST"
python3 -B "$REG_CLI" --root "$NEST" init >/dev/null 2>&1
mkdir -p "$NEST/src"
printf 'x = 1\n' > "$NEST/src/loaders.py"
python3 -B "$REG_CLI" --root "$NEST" new --kind decision --title 'Parent record' \
    --affects 'src/loaders.py' --disposition accepted >/dev/null 2>&1

CHILD="$NEST/child"
git_repo "$CHILD"
mkdir -p "$CHILD/src/deep"
printf 'x = 1\n' > "$CHILD/src/loaders.py"

expect_pass "nested: the parent fixture record exists to be wrongly found" \
    bash -c "ls '$NEST/docs/adr' | grep -q -- '-0001-'"

# Read-only, and asked in the one form that cannot answer correctly by accident.
# `query --file` is NOT that form: from the child it already printed "no
# records" while resolved to the parent, because the parent-relative spelling of
# the child's file is `child/src/loaders.py` and matches no glob. Right answer,
# wrong root -- so it would pass either side of this fix and pin nothing. A
# whole-registry listing has no such escape: every parent record is in it.
child_query="$( cd "$CHILD" && timeout 30 python3 -B "$REG_CLI" query --disposition accepted 2>&1 )"
expect_pass "nested: a listing in the child does not return the parent's records" \
    bash -c "! printf '%s' \"\$1\" | grep -q 'Parent record'" _ "$child_query"
expect_pass "nested: ... it reports the child's own empty registry" \
    bash -c "printf '%s' \"\$1\" | grep -q 'no records'" _ "$child_query"

# Same question from a subdirectory: the walk must still stop at the child's
# `.git` rather than continuing past it.
deep_lint="$( cd "$CHILD/src/deep" && timeout 30 python3 -B "$REG_CLI" lint 2>&1 )"
expect_pass "nested: a lint from deep inside the child sees no parent records" \
    bash -c "printf '%s' \"\$1\" | grep -qE '(^|[^0-9])0 record'" _ "$deep_lint"

# And the write. `reg new` with no --root is the operation that made this
# expensive: the record was allocated out of the parent's counter and filed in
# the parent's directory, so it governed a path the parent does not contain.
PARENT_ADRS_BEFORE="$(ls "$NEST/docs/adr" | sort)"
( cd "$CHILD" && timeout 30 python3 -B "$REG_CLI" new --kind decision \
    --title 'Child record' --affects 'src/loaders.py' \
    --disposition accepted ) >/dev/null 2>&1
expect_eq "nested: a write in the child added nothing to the parent's registry" \
    "$PARENT_ADRS_BEFORE" "$(ls "$NEST/docs/adr" | sort)"
# `compgen -G` rather than `ls | grep`: the child's record directory does not
# exist at all when this assertion fails, and `ls` would report that on stderr
# -- noise in the output of a suite whose failures should read as findings.
expect_pass "nested: ... it landed in the child's own registry instead" \
    bash -c "compgen -G '$CHILD/docs/adr/*-0001-*.md' > /dev/null"

# An explicit --root is bounded by the same rule for the reading side.
expect_pass "nested: --root <child> reads the child's registry, not the parent's" \
    bash -c "! (cd / && timeout 30 python3 -B '$REG_CLI' --root '$CHILD' query --file src/loaders.py 2>&1) | grep -q 'Parent record'"

printf '\n== discovery from a subdirectory still resolves relative arguments ==\n'

# The chdir is deliberately CONDITIONAL on an explicit --root. Making it
# unconditional would look tidier and would turn this exact invocation into a
# silent "no records": `--file` is resolved against the cwd, so chdir'ing to the
# repository root first makes `loaders.py` mean a file at the root that does not
# exist. A wrong answer, printed confidently, is the failure this whole audit is
# closing -- so it is pinned here rather than left to a comment.
SUBREPO="$SANDBOX_ROOT/subrepo"
git_repo "$SUBREPO"
python3 -B "$REG_CLI" --root "$SUBREPO" init >/dev/null 2>&1
mkdir -p "$SUBREPO/src"
printf 'x = 1\n' > "$SUBREPO/src/loaders.py"
python3 -B "$REG_CLI" --root "$SUBREPO" new --kind decision --title 'Subdir record' \
    --affects 'src/loaders.py' --disposition accepted >/dev/null 2>&1

sub_query="$( cd "$SUBREPO/src" && timeout 30 python3 -B "$REG_CLI" query --file loaders.py 2>&1 )"
expect_pass "subdir: a relative --file still resolves against the cwd" \
    bash -c "printf '%s' \"\$1\" | grep -q 'Subdir record'" _ "$sub_query"

printf '\n== a symlinked root and a symlinked file path resolve to the tree ==\n'

# `abspath` normalises `..` textually and leaves symlinks in place, so two
# spellings of one file compare unequal. Both halves of `reg` compare paths:
# `--root` against the cwd Python reads back (which is PHYSICAL on Linux), and
# the hook's `file_path` against the root. A symlinked spelling on either side
# produced a `../` relative path, which matches no glob -- so `query --file`
# printed "no records" and the hook said nothing at all, for a file the
# registry does govern. Both are confident wrong answers, which is the failure
# this whole audit is closing.
REPOA="$SANDBOX_ROOT/repoA"
git_repo "$REPOA"
python3 -B "$REG_CLI" --root "$REPOA" init >/dev/null 2>&1
mkdir -p "$REPOA/src"
printf 'x = 1\n' > "$REPOA/src/m.py"
python3 -B "$REG_CLI" --root "$REPOA" new --kind decision --title 'Linked record' \
    --affects 'src/m.py' --disposition accepted >/dev/null 2>&1

LINKA="$SANDBOX_ROOT/linkA"
ln -s "$REPOA" "$LINKA"

expect_pass "symlink: the fixture record exists to be found" \
    bash -c "compgen -G '$REPOA/docs/adr/*-0001-*.md' > /dev/null"

# Run from `/` so nothing but --root can select the tree.
link_query="$( cd / && timeout 30 python3 -B "$REG_CLI" --root "$LINKA" query --file src/m.py 2>&1 )"
expect_pass "--root <symlink>: the record anchored to src/m.py is found" \
    bash -c "printf '%s' \"\$1\" | grep -q 'Linked record'" _ "$link_query"

lp_payload() {  # lp_payload <file_path> <cwd> -> one PostToolUse payload
    python3 -c 'import json, sys
print(json.dumps({"session_id": "canon-probe",
                  "hook_event_name": "PostToolUse",
                  "cwd": sys.argv[2],
                  "tool_input": {"file_path": sys.argv[1]}}))' "$1" "$2"
}

# REG_HOOK_NO_DEDUP=1: the two invocations name the same repo-relative path
# once this is fixed, so the second would be suppressed as "unchanged" and the
# comparison would pass on a dedup, not on canonicalisation.
#
# `python3 -c`, never `python3 - <<'PY'`: a heredoc IS stdin and would eat the
# hook response this is meant to read.
lp_ctx() {  # lp_ctx <root> <file_path> <cwd> -> the additionalContext text
    printf '%s' "$(lp_payload "$2" "$3")" \
        | REG_HOOK_NO_DEDUP=1 timeout 30 python3 -B "$REG_CLI" --root "$1" hook 2>/dev/null \
        | python3 -c 'import json, sys
raw = sys.stdin.read()
if raw.strip():
    sys.stdout.write(json.loads(raw)["hookSpecificOutput"]["additionalContext"])'
}

CTX_REAL="$(lp_ctx "$REPOA" "$REPOA/src/m.py" "$REPOA")"
CTX_LINK="$(lp_ctx "$REPOA" "$LINKA/src/m.py" "$LINKA")"

# Asserted first, and separately: without it the byte-for-byte comparison below
# is satisfied by two empty strings -- a suite that passes because the hook
# stopped speaking entirely.
expect_pass "hook: the real file_path emits the governing record at all" \
    bash -c "printf '%s' \"\$1\" | grep -q 'Linked record'" _ "$CTX_REAL"
expect_eq "hook: a file_path through the symlink emits the identical context" \
    "$CTX_REAL" "$CTX_LINK"

# The third spelling, and the weakest of the three on this platform: Linux
# `os.getcwd()` already reports the physical path, so discovery from inside the
# symlink lands on the real root by construction. Pinned anyway -- it is the
# case a future "resolve the cwd logically, it reads better" change breaks, and
# the one the other two probes would not catch.
cwd_query="$( cd "$LINKA" && timeout 30 python3 -B "$REG_CLI" query --file src/m.py 2>&1 )"
expect_pass "cwd inside the symlink: discovery resolves to the same root" \
    bash -c "printf '%s' \"\$1\" | grep -q 'Linked record'" _ "$cwd_query"

printf '\n== one resolver: every caller path is read from the cwd ==\n'

# Finding #6. `query --file` abspath'd first (cwd-relative), the inspect passes
# read a relative argument as ROOT-relative, and the hook joined root+candidate
# -- one question, three answers. The middle one is the expensive kind of wrong:
# `cd sub && reg scan a.sh` resolved to `<root>/a.sh`, which does not exist, so
# the file was dropped and the run printed "0 scanned file(s)" and exited 0. A
# clean report over a file nobody opened.
ONE="$SANDBOX_ROOT/one"
git_repo "$ONE"
python3 -B "$REG_CLI" --root "$ONE" init >/dev/null 2>&1
mkdir -p "$ONE/sub"
printf '#!/usr/bin/env bash\ncat missing.txt 2>/dev/null\n' > "$ONE/sub/a.sh"
printf '#!/usr/bin/env bash\nrm nothing || true\n' > "$ONE/other.sh"
python3 -B "$REG_CLI" --root "$ONE" new --kind decision --title 'Subfile record' \
    --affects 'sub/a.sh' --disposition accepted >/dev/null 2>&1

# Run from `sub/` WITHOUT --root: that is the behaviour under test. With --root
# main() chdirs to it, so the two readings coincide and the probe proves nothing.
from_sub() {   # from_sub <args...> -> stdout+stderr
    ( cd "$ONE/sub" && timeout 30 python3 -B "$REG_CLI" "$@" 2>&1 )
}
from_sub_rc() {
    ( cd "$ONE/sub" && timeout 30 python3 -B "$REG_CLI" "$@" ) >/dev/null 2>&1
    printf '%s' "$?"
}

out="$(from_sub scan -v a.sh)"
expect_pass "cwd: scan a.sh from sub/ addresses sub/a.sh" \
    bash -c "printf '%s' \"\$1\" | grep -q 'sub/a.sh:'" _ "$out"
# The non-vacuity half: the old behaviour's signature was a clean run over
# nothing, which `grep -q sub/a.sh` would fail on for the right reason but a
# summary-only assertion would not.
expect_pass "cwd: ... and reports one scanned file, not zero" \
    bash -c "printf '%s' \"\$1\" | grep -q 'in 1 of 1 scanned file'" _ "$out"

out="$(from_sub tool flags a.sh)"
expect_pass "cwd: tool flags a.sh from sub/ reads one file, not zero" \
    bash -c "printf '%s' \"\$1\" | grep -q 'in 1 file(s)'" _ "$out"

out="$(from_sub query --file a.sh)"
expect_pass "cwd: query --file a.sh from sub/ finds the record on sub/a.sh" \
    bash -c "printf '%s' \"\$1\" | grep -q 'Subfile record'" _ "$out"

# Upward, through `..`: the one spelling a root-relative reading cannot express
# at all -- it would look for `<root>/../other.sh`, outside the repo.
out="$(from_sub scan -v ../other.sh)"
expect_pass "cwd: scan ../other.sh from sub/ addresses other.sh at the root" \
    bash -c "printf '%s' \"\$1\" | grep -q '^other.sh:'" _ "$out"
expect_pass "cwd: ... and does not reach into sub/" \
    bash -c "! printf '%s' \"\$1\" | grep -q 'sub/a.sh'" _ "$out"

printf '\n== a path that could not be read is SAID, not swallowed ==\n'

# Dropping in silence is the same failure as resolving wrongly: the caller gets
# an exit 0 and a clean-looking line over a file that was never opened.
out="$(from_sub scan nope.sh)"
expect_pass "skip: a missing argument is named on stderr" \
    bash -c "printf '%s' \"\$1\" | grep -qF 'reg scan: skipped nope.sh: no such file'" _ "$out"
expect_pass "skip: ... and counted in the summary line" \
    bash -c "printf '%s' \"\$1\" | grep -q '0 scanned file(s), 1 skipped'" _ "$out"
expect_eq "skip: ... and the advisory pass still exits 0" \
    "0" "$(from_sub_rc scan nope.sh)"

out="$(from_sub scan /etc/hostname)"
expect_pass "skip: an out-of-repo argument is named as outside, not as missing" \
    bash -c "printf '%s' \"\$1\" | grep -qF 'reg scan: skipped /etc/hostname: not in this repository'" _ "$out"
expect_eq "skip: ... still exits 0" "0" "$(from_sub_rc scan /etc/hostname)"

# The prefix names the subcommand that asked. A generic `reg:` leaves the reader
# attributing the line to whichever of three passes a pre-commit hook ran.
out="$(from_sub tool flags nope.sh)"
expect_pass "skip: tool flags names itself in the skip line" \
    bash -c "printf '%s' \"\$1\" | grep -qF 'reg tool flags: skipped nope.sh: no such file'" _ "$out"

# `query --file` has no summary to count in, so it says it on stderr and keeps
# the listing honest rather than printing "no records anchored to /etc/hostname".
out="$(from_sub query --file /etc/hostname)"
expect_pass "skip: query --file says an out-of-repo path is outside the repo" \
    bash -c "printf '%s' \"\$1\" | grep -qF 'reg query: /etc/hostname: not in this repository'" _ "$out"

printf '\n== the hook does not read the store to answer about a foreign file ==\n'

# REG_TRACE_LOAD=1 makes Store.load announce itself, which is the only way to
# tell "exited 0 having read nothing" apart from "read every record and found
# none" -- the two are identical from outside. `_hook_paths` used to keep an
# `outside` bucket, so a payload naming only a foreign path still passed the
# emptiness guard and loaded the whole registry to discover it had no answer.
hook_payload() {  # hook_payload <file_path> -> one PostToolUse payload
    printf '{"hook_event_name":"PostToolUse","tool_input":{"file_path":"%s"}}' "$1"
}

# Captured into a variable, and the payload arrives by here-string rather than
# through a pipe: the bare `cmd 2>&1 >/dev/null` form is SC2069 at statement
# level, exactly as `rp_err` above notes.
hook_trace() {   # hook_trace <file_path> -> stderr of the run
    local err
    err="$( cd "$ONE" && REG_TRACE_LOAD=1 timeout 30 python3 -B "$REG_CLI" hook \
        <<<"$(hook_payload "$1")" 2>&1 >/dev/null )"
    printf '%s' "$err"
}
hook_rc() {
    ( cd "$ONE" && timeout 30 python3 -B "$REG_CLI" hook <<<"$(hook_payload "$1")" ) \
        >/dev/null 2>&1
    printf '%s' "$?"
}

# The control, asserted FIRST: without it "the line is absent" is satisfied by a
# trace that never fires at all, and the suite passes on a broken probe.
expect_pass "hook: an in-repo file_path DOES load the store (the probe works)" \
    bash -c "printf '%s' \"\$1\" | grep -q 'reg: store loaded'" _ "$(hook_trace "$ONE/sub/a.sh")"
expect_pass "hook: a file_path outside the repo loads nothing at all" \
    bash -c "! printf '%s' \"\$1\" | grep -q 'reg: store loaded'" _ "$(hook_trace "/etc/hostname")"
expect_eq "hook: ... and still exits 0, silently" "0" "$(hook_rc "/etc/hostname")"

printf '\n== a no-argument inspect pass reads the whole tree from any cwd ==\n'

# The same defect one step along, and it is worth stating precisely because the
# first fix RELOCATED it rather than removing it. With no path arguments the
# three inspect passes build their own list from `iter_repo_files`, which walks
# from the ROOT and yields root-relative paths. Feeding that list to a
# cwd-relative reading makes every entry resolve against the wrong base the
# moment the command is run from a subdirectory -- `sub/a.sh` becomes
# `<root>/sub/sub/a.sh` -- so `cd sub && reg scan` reported
# "0 scanned file(s), 4 skipped" while the same command at the root read them
# all. CI never saw it: pre-commit runs from the root and hands its files over
# by name. A generated listing is not a caller path and no longer goes through
# the caller-path resolver.
count_of() {  # count_of <output> <extended-regex with one capture> -> the number
    printf '%s' "$1" | grep -oE "$2" | head -1
}
from_root() {  # from_root <args...> -> stdout+stderr
    ( cd "$ONE" && timeout 30 python3 -B "$REG_CLI" "$@" 2>&1 )
}
# stderr alone, captured in a variable: the bare `cmd 2>&1 >/dev/null` form is
# SC2069 at statement level, as `rp_err` above notes.
from_sub_err() {
    local err
    err="$( cd "$ONE/sub" && timeout 30 python3 -B "$REG_CLI" "$@" 2>&1 >/dev/null )"
    printf '%s' "$err"
}

# scan: the count is "in F of N scanned file(s)", and both halves have to match.
root_scan="$(count_of "$(from_root scan)" 'in [0-9]+ of [0-9]+ scanned file')"
sub_scan="$(count_of "$(from_sub scan)" 'in [0-9]+ of [0-9]+ scanned file')"
expect_pass "whole-tree: the root run scans a non-zero number of files" \
    bash -c "[[ -n \"\$1\" && \"\$1\" != 'in 0 of 0 scanned file' ]]" _ "$root_scan"
expect_eq "whole-tree: scan with no arguments reads the same tree from sub/" \
    "$root_scan" "$sub_scan"
expect_eq "whole-tree: ... and skips nothing on the way" \
    "" "$(from_sub_err scan)"

# tool flags: "in N file(s)".
root_flags="$(count_of "$(from_root tool flags)" 'in [0-9]+ file')"
sub_flags="$(count_of "$(from_sub tool flags)" 'in [0-9]+ file')"
expect_pass "whole-tree: the root tool-flags run reads a non-zero number of files" \
    bash -c "[[ -n \"\$1\" && \"\$1\" != 'in 0 file' ]]" _ "$root_flags"
expect_eq "whole-tree: tool flags with no arguments reads the same tree from sub/" \
    "$root_flags" "$sub_flags"
expect_eq "whole-tree: ... and skips nothing on the way" \
    "" "$(from_sub_err tool flags)"

# tool discover reports command NAMES rather than a file tally, so the whole
# report is the comparison -- and that is the stronger assertion here: a run
# that read nothing proposes nothing.
root_disc="$(from_root tool discover)"
sub_disc="$(from_sub tool discover)"
expect_pass "whole-tree: the root tool-discover run finds a command to report" \
    bash -c "printf '%s' \"\$1\" | grep -q 'undeclared command'" _ "$root_disc"
expect_eq "whole-tree: tool discover with no arguments reads the same tree from sub/" \
    "$root_disc" "$sub_disc"
expect_eq "whole-tree: ... and skips nothing on the way" \
    "" "$(from_sub_err tool discover)"

printf '\n== an in-tree name that resolves OUT of the tree says which it is ==\n'

# `repo_rel` canonicalises, so a symlink inside the repository pointing outside
# it returns None -- the same answer it gives `/etc/hostname`. The skip line
# said "not in this repository" for both, which is false on its face for a name
# sitting in the tree: the reader goes looking for a typo in a path they can
# `ls`. The two are the same outcome and different facts, and only the second is
# fixed by re-pointing a link.
#
# Placed last on purpose: it puts a symlink in `$ONE`, and the whole-tree
# comparisons above assert that a no-argument pass skips nothing.
mkdir -p "$ONE/src" "$SANDBOX_ROOT/outsidetree"
printf '#!/usr/bin/env bash\ntrue\n' > "$SANDBOX_ROOT/outsidetree/out.sh"
ln -s "$SANDBOX_ROOT/outsidetree/out.sh" "$ONE/src/out.sh"
out="$(from_root scan src/out.sh)"
expect_pass "skip: an in-tree symlink out of the tree is named as resolving out" \
    bash -c "printf '%s' \"\$1\" | grep -qF 'reg scan: skipped src/out.sh: resolves outside this repository (symlink)'" _ "$out"
# The control: the wording for a path that genuinely is not in the tree is
# unchanged, or the line above would be satisfied by renaming every skip.
out="$(from_root scan /etc/hostname)"
expect_pass "skip: ... while a foreign absolute path still reads as not in the repo" \
    bash -c "printf '%s' \"\$1\" | grep -qF 'reg scan: skipped /etc/hostname: not in this repository'" _ "$out"
expect_eq "skip: ... and the advisory pass still exits 0" "0" \
    "$( ( cd "$ONE" && timeout 30 python3 -B "$REG_CLI" scan src/out.sh ) >/dev/null 2>&1; printf '%s' "$?" )"


printf '\n== query --file takes a directory or a glob, and names a missing path ==\n'

# `query --file` answered for ONE exact path. A directory or a glob -- the
# natural way to ask "what governs this area before I change it" -- matched no
# anchor and printed "no records anchored to src/", and so did a typo, both at
# exit 0: the confident "nothing governs this" the registry exists to refuse.
QF="$SANDBOX_ROOT/queryfile"
git_repo "$QF"
mkdir -p "$QF/src/deep" "$QF/lib"
printf 'a = 1\n' > "$QF/src/a.py"
printf 'd = 1\n' > "$QF/src/deep/d.py"
printf 'true\n'  > "$QF/lib/c.sh"
python3 -B "$REG_CLI" --root "$QF" init >/dev/null 2>&1
qf_new() {   # qf_new <title> <glob> -> the new id
    python3 -B "$REG_CLI" --root "$QF" new --kind decision --disposition accepted --title "$1" \
        --reason r --reopen-when never --affects "$2" 2>/dev/null | awk '{print $1}'
}
R_A="$(qf_new "On a" src/a.py)"
# `src/deep/*.py`, not `src/**/*.py`: `**/` matches zero directories, so the
# latter governs src/a.py and every missing src/*.py as well.
R_DEEP="$(qf_new "On deep" 'src/deep/*.py')"
R_LIB="$(qf_new "On lib" 'lib/*.sh')"
R_FUT="$(qf_new "On a file not written yet" src/future.py)"
# Guarded: an empty id would make every has_all below pass vacuously.
expect_pass "the four fixture records were created" \
    bash -c '[[ -n "$1" && -n "$2" && -n "$3" && -n "$4" ]]' _ "$R_A" "$R_DEEP" "$R_LIB" "$R_FUT"
qf() { ( cd "$QF" && timeout 30 python3 -B "$REG_CLI" query "$@" 2>&1 ); }
qf_rc() { ( cd "$QF" && timeout 30 python3 -B "$REG_CLI" query "$@" ) >/dev/null 2>&1; printf '%s' "$?"; }
has_all() { local out="$1"; shift; local id; for id in "$@"; do [[ "$out" == *"$id"* ]] || return 1; done; }
has_none() { local out="$1"; shift; local id; for id in "$@"; do [[ "$out" != *"$id"* ]] || return 1; done; }

out="$(qf --file src)"
expect_pass "a directory returns every record governing a file under it" has_all "$out" "$R_A" "$R_DEEP"
expect_pass "...including one anchored to a file under it that does not exist yet" has_all "$out" "$R_FUT"
expect_pass "...and nothing outside it" has_none "$out" "$R_LIB"
expect_pass "...and the label says it is a directory" grep -q 'under src/' <<<"$out"
out="$(qf --file src/)"
expect_pass "a trailing slash is the same directory" has_all "$out" "$R_A" "$R_DEEP" "$R_FUT"
out="$( cd "$QF/src" && timeout 30 python3 -B "$REG_CLI" query --file . 2>&1 )"
expect_pass "'.' from a subdirectory means that subdirectory" \
    bash -c 'has_all() { local o="$1"; shift; for i; do [[ "$o" == *"$i"* ]] || return 1; done; }; has_all "$1" "$2" "$3" && [[ "$1" != *"$4"* ]]' _ "$out" "$R_A" "$R_DEEP" "$R_LIB"
out="$(qf --file 'src/*.py')"
expect_pass "a glob returns the records governing the files it matches" has_all "$out" "$R_A" "$R_FUT"
expect_pass "...with the anchor's own rules: * stops at /" has_none "$out" "$R_DEEP" "$R_LIB"
out="$(qf --file '**/*.sh')"
expect_pass "** crosses directories" bash -c '[[ "$1" == *"$2"* && "$1" != *"$3"* ]]' _ "$out" "$R_LIB" "$R_A"
out="$(qf --file src --json)"
expect_pass "--json takes a directory too" \
    python3 -c 'import json,sys; ids={r["id"] for r in json.loads(sys.argv[1])}; sys.exit(0 if {sys.argv[2],sys.argv[3]} <= ids and sys.argv[4] not in ids else 1)' "$out" "$R_A" "$R_DEEP" "$R_LIB"

out="$(qf --file src/nope.py)"
expect_pass "a path that does not exist and governs nothing is named on stderr" \
    grep -qF 'reg query: src/nope.py: no such file or directory in this repository' <<<"$out"
expect_pass "...and the label does not read as a clean answer" grep -q 'no such file' <<<"$(qf --file src/nope.py 2>/dev/null)"
expect_eq "...exit 0, as for a path outside the repository" "0" "$(qf_rc --file src/nope.py)"
out="$(qf --file src/future.py)"
expect_pass "a missing path that IS anchored returns its records, and still says it is missing" \
    bash -c '[[ "$1" == *"$2"* && "$1" == *"no such file or directory in this repository; showing the records"* ]]' _ "$out" "$R_FUT"
out="$(qf --file 'nowhere/*.py')"
expect_pass "a glob matching no file is named on stderr" \
    grep -qF "reg query: nowhere/*.py: matches no file in this repository" <<<"$out"
out="$(qf --file src/a.py)"
expect_pass "an exact file is answered as before" \
    bash -c '[[ "$1" == *"$2"* && "$1" == *"anchored to src/a.py"* && "$1" != *"$3"* ]]' _ "$out" "$R_A" "$R_LIB"

test_summary
