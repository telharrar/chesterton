#!/usr/bin/env bash
# Description: `reg verify` -- the opt-in runner for a record's `check` command.
#
# `reopen_when` was never evaluated: a falsifier that is a command sits in a
# YAML field where nothing can run it, so a deferral whose psql count had been
# answering "reopen" for five days went unnoticed. `check` (Task 1) carries the
# command; this suite pins the half that runs it.
#
# What it pins, and the failure each one prevents:
#
#   * opt-in per repository. A registry field that suddenly executes is the
#     surprise this tool exists to refuse, so an un-configured repo PRINTS the
#     commands and names the key -- it never runs them and it is never silent.
#   * four outcomes over three exit codes. "could not measure" (4), "measured
#     and it holds" (0) and "it has reopened" (5) must never share a code, or a
#     caller reading `$?` cannot tell a broken check from a healthy one.
#     NO-CHECK moves nothing: most records are prose and that is expected.
#   * exit >= 2, a timeout and a missing script are all UNEVALUABLE. An exit 2
#     read as HOLDS is the silent degradation: a check that stopped working
#     reports "fine" forever.
#   * `reg verify` WRITES NO RECORD. It reads records and runs commands; a runner
#     that stamped a result into the record would make the registry a database.
#     Its one write is the last outcome per record, in the clone's git dir.
#   * `--migrate` reports and only `--apply` writes, and neither runs a check.
#     The split is chosen by a marker search, which is a guess about where a
#     sentence ends -- so the worklist has to be readable before anything is
#     rewritten, and `--migrate` beside a record selector is refused rather
#     than silently read as "run these", which in an opted-in repository would
#     execute every command the caller asked only to LIST.
#   * reglib/verify.py is imported by `cmd_verify` and by nothing else (ADR-0270's
#     rule, extended): neither lint, nor the pre-commit gate, nor the retrieval
#     hook may reach a module that executes repository-supplied commands.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
REG="$REPO_ROOT/reg.py"
[[ -f "$REG" ]] || { printf 'missing: %s\n' "$REG"; exit 1; }
command -v git >/dev/null || { printf 'git is required for this suite\n'; exit 1; }

# A git hook is handed a RELATIVE GIT_INDEX_FILE and this suite runs from one as
# a pre-commit hook; inherited, every `git -C "$sandbox"` below would stage into
# the caller's index instead of the fixture's. Nothing here wants the caller's
# git state.
unset GIT_INDEX_FILE GIT_DIR GIT_WORK_TREE GIT_PREFIX GIT_CONFIG_PARAMETERS

SANDBOX_ROOT="$(mktemp -d)"
cleanup() { rm -rf "${SANDBOX_ROOT:?}"; return 0; }
trap cleanup EXIT

# Identity per invocation, never global config (tests/test_reg_identity.sh, same
# reason): a machine with no user.email must still be able to run this suite.
G=(-c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null)
git_() { local d="$1"; shift; git "${G[@]}" -C "$d" "$@"; }

# Commit everything in the fixture. Records have to be TRACKED before the
# "verify wrote no record" assertions below mean anything: an untracked record
# is reported by `git status` whatever verify did or did not do, so the
# assertion would fail on a clean run and pass on no run at all.
snap() { local d="$1" msg="$2"; git_ "$d" add -A >/dev/null 2>&1; git_ "$d" commit -qm "$msg" >/dev/null 2>&1; }

new_repo() {  # a git repository with an initialised registry
    local d
    d="$(mktemp -d "$SANDBOX_ROOT/repo.XXXXXX")"
    git init -q -b main "$d" >/dev/null 2>&1
    python3 -B "$REG_CLI" --root "$d" init >/dev/null 2>&1
    printf '%s' "$d"
}

mk_check() {  # mk_check <dir> <title> [check]
    local d="$1" title="$2"; shift 2
    local extra=()
    [[ $# -gt 0 ]] && extra=(--check "$1")
    python3 -B "$REG_CLI" --root "$d" new --kind decision --disposition accepted \
        --title "$title" --reason r --reopen-when "Prose." --affects f \
        "${extra[@]}" >/dev/null 2>&1
}

printf '\n=== verify is opt-in and prints instead of running until it is ===\n'
V="$(new_repo)"
printf 'x\n' > "$V/f"
snap "$V" base
mk_check "$V" "Holds"   "test -e nope"           # exits 1 -> HOLDS
mk_check "$V" "Reopens" "test -e f"              # exits 0 -> REOPEN
mk_check "$V" "Broken"  "no-such-command-zz f"   # 127 -> UNEVALUABLE
mk_check "$V" "Prose only"                       # no check at all -> NO-CHECK
snap "$V" records
OUT="$(python3 -B "$REG_CLI" --root "$V" verify 2>&1)"; RC=$?
expect_eq "disabled: exit 0" "0" "$RC"
expect_pass "disabled: every check is printed with its id" \
    bash -c '[[ "$1" == *"ADR-0001"*"test -e nope"* && "$1" == *"ADR-0002"*"test -e f"* ]]' _ "$OUT"
expect_pass "disabled: nothing ran (no outcome word appears)" \
    bash -c '[[ "$1" != *"HOLDS"* && "$1" != *"REOPEN"* && "$1" == *"printed, not run"* && "$1" == *"verify: enabled"* ]]' _ "$OUT"
printf 'verify: enabled\n' >> "$V/.reg/config"
OUT="$(python3 -B "$REG_CLI" --root "$V" verify --print-only 2>&1)"; RC=$?
expect_pass "--print-only overrides enabled and runs nothing" \
    bash -c '[[ $2 -eq 0 && "$1" != *"HOLDS"* ]]' _ "$OUT" "$RC"
# Both readings carry a notice, worded for the cause. A listing with none reads
# as a run in which every check passed silently -- which is the one thing this
# output must never be mistaken for.
expect_pass "--print-only says so: printed, not run" \
    bash -c '[[ "$1" == *"printed, not run"* && "$1" == *"--print-only"* ]]' _ "$OUT"

# A misspelt value is the one failure this key has no other symptom for: it
# leaves the runner OFF, and off prints exactly what a repository that never
# opted in prints. So the word has to come back on stderr.
W="$(new_repo)"; printf 'x\n' > "$W/f"
mk_check "$W" "Reopens" "test -e f"
printf 'verify: enabld\n' >> "$W/.reg/config"
OUT="$(python3 -B "$REG_CLI" --root "$W" verify 2>&1)"; RC=$?
expect_pass "a typo'd verify value is named back and leaves the runner off" \
    bash -c '[[ $2 -eq 0 && "$1" == *"enabld"* && "$1" != *"REOPEN"* ]]' _ "$OUT" "$RC"

printf '\n=== four outcomes, three exit codes ===\n'
OUT="$(python3 -B "$REG_CLI" --root "$V" verify --all 2>&1)"; RC=$?
expect_eq "a REOPEN makes the exit code 5" "5" "$RC"
expect_pass "each record gets its outcome" \
    bash -c '[[ "$1" == *"ADR-0001"*"HOLDS"* && "$1" == *"ADR-0002"*"REOPEN"* && "$1" == *"ADR-0003"*"UNEVALUABLE"* && "$1" == *"ADR-0004"*"NO-CHECK"* ]]' _ "$OUT"
expect_pass "every command is echoed before it runs" bash -c '[[ "$1" == *"\$ test -e nope"* ]]' _ "$OUT"
OUT="$(python3 -B "$REG_CLI" --root "$V" verify ADR-0001 ADR-0004 2>&1)"; RC=$?
expect_eq "HOLDS plus NO-CHECK is exit 0" "0" "$RC"
# 3 is every command's "no repository". REOPEN used to share it, so a verify
# run outside a repository read as a fired falsifier to anything branching on
# the code alone.
NR="$(mktemp -d "$SANDBOX_ROOT/norepo.XXXXXX")"
python3 -B "$REG_CLI" --root "$NR" verify --all >/dev/null 2>&1; RC=$?
expect_eq "verify outside a repository exits 3, which no outcome uses" "3" "$RC"
OUT="$(python3 -B "$REG_CLI" --root "$V" verify ADR-0001 ADR-0003 2>&1)"; RC=$?
expect_eq "HOLDS plus UNEVALUABLE is exit 4" "4" "$RC"
expect_pass "UNEVALUABLE shows the command's own failure" bash -c '[[ "$1" == *"127"* || "$1" == *"not found"* ]]' _ "$OUT"
# Asserted HERE as well as at the end of the section, and the two are not
# redundant: the records made below are untracked when they are made, so the
# commit that tracks them would absorb any edit the runs above had made.
expect_pass "verify modified no tracked record" \
    bash -c 'cd "$1" && [[ -z "$(git status --porcelain --untracked-files=no docs)" ]]' _ "$V"
# Twice the 1s timeouts below, and no longer: the runs that let it finish
# (--timeout 10, and --all) each wait it out.
mk_check "$V" "Slow" "sleep 2"
mk_check "$V" "Exit two" "exit 2"
mkdir -p "$V/.reg/checks"; printf '#!/usr/bin/env bash\nexit 1\n' > "$V/.reg/checks/s.sh"
mk_check "$V" "Script" ".reg/checks/s.sh"
mk_check "$V" "Missing script" ".reg/checks/none.sh"
mk_check "$V" "Pipefail" "false | true"
snap "$V" checks
OUT="$(python3 -B "$REG_CLI" --root "$V" verify ADR-0005 --timeout 1 2>&1)"; RC=$?
expect_pass "a timeout is UNEVALUABLE, exit 4" bash -c '[[ $2 -eq 4 && "$1" == *"UNEVALUABLE"* && "$1" == *"timeout"* ]]' _ "$OUT" "$RC"
# The timeout is a property of the REPOSITORY's checks, not of one caller's
# memory: a registry whose checks run test suites needs longer than 30s, and
# until `verify_timeout` existed only a caller who knew to pass --timeout got an
# answer from them (TODO-0344). The flag still wins, for a one-off run.
printf 'verify_timeout: 1\n' >> "$V/.reg/config"
OUT="$(python3 -B "$REG_CLI" --root "$V" verify ADR-0005 2>&1)"; RC=$?
expect_pass "verify_timeout in .reg/config sets the timeout with no flag" \
    bash -c '[[ $2 -eq 4 && "$1" == *"timeout after 1s"* ]]' _ "$OUT" "$RC"
OUT="$(python3 -B "$REG_CLI" --root "$V" verify ADR-0005 --timeout 10 2>&1)"; RC=$?
expect_pass "--timeout overrides verify_timeout" \
    bash -c '[[ $2 -eq 5 && "$1" == *"REOPEN"* && "$1" != *"timeout after"* ]]' _ "$OUT" "$RC"
# Written and unreadable is refused by name, never replaced by 30 (ADR-0347):
# `verify_timeout: 3OO` silently running at 30s is the TODO this closes, again.
for bad in 3OO 0 -5; do
    sed -i "s/^verify_timeout: .*/verify_timeout: $bad/" "$V/.reg/config"
    OUT="$(python3 -B "$REG_CLI" --root "$V" verify ADR-0001 2>&1)"; RC=$?
    expect_pass "verify_timeout: $bad is refused, naming the key" \
        bash -c '[[ $2 -ne 0 && $2 -ne 3 && $2 -ne 4 && "$1" == *"verify_timeout"* && "$1" != *"HOLDS"* ]]' _ "$OUT" "$RC"
done
sed -i '/^verify_timeout: /d' "$V/.reg/config"
OUT="$(python3 -B "$REG_CLI" --root "$V" verify ADR-0006 2>&1)"; RC=$?
expect_pass "exit 2 is UNEVALUABLE, not HOLDS" bash -c '[[ $2 -eq 4 && "$1" == *"UNEVALUABLE"* ]]' _ "$OUT" "$RC"
OUT="$(python3 -B "$REG_CLI" --root "$V" verify ADR-0007 2>&1)"; RC=$?
expect_pass "a script path is run with bash and HOLDS" bash -c '[[ $2 -eq 0 && "$1" == *"HOLDS"* ]]' _ "$OUT" "$RC"
OUT="$(python3 -B "$REG_CLI" --root "$V" verify ADR-0008 2>&1)"; RC=$?
expect_pass "a missing script is UNEVALUABLE" bash -c '[[ $2 -eq 4 ]]' _ "$OUT" "$RC"
OUT="$(python3 -B "$REG_CLI" --root "$V" verify ADR-0009 2>&1)"; RC=$?
expect_pass "pipefail is on: a failing left side is exit 1, HOLDS" bash -c '[[ $2 -eq 0 && "$1" == *"HOLDS"* ]]' _ "$OUT" "$RC"
OUT="$(python3 -B "$REG_CLI" --root "$V" verify --all --json 2>&1)"
expect_pass "--json is a list with outcome per id" \
    python3 -c 'import json,sys; d=json.loads(sys.argv[1]); o={x["id"]:x["outcome"] for x in d}; sys.exit(0 if o["ADR-0001"]=="HOLDS" and o["ADR-0002"]=="REOPEN" and o["ADR-0004"]=="NO-CHECK" else 1)' "$OUT"
# The terminal shows a failing check's own output under the outcome; --json
# suppresses BOTH that tail and the `$ <check>` echo, so without `output` in the
# document a --json caller reads an outcome word with no evidence behind it.
expect_pass "--json carries each check's own output as evidence" \
    python3 -c 'import json,sys; d=json.loads(sys.argv[1]); o={x["id"]: x for x in d}; sys.exit(0 if o["ADR-0003"]["outcome"]=="UNEVALUABLE" and "127" in o["ADR-0003"]["output"] else 1)' "$OUT"
expect_pass "verify wrote no record" bash -c 'cd "$1" && [[ -z "$(git status --porcelain docs)" ]]' _ "$V"

printf '\n=== --changed selects by anchored paths ===\n'
printf 'y\n' > "$V/g"; snap "$V" more
python3 -B "$REG_CLI" --root "$V" new --kind decision --disposition accepted --title "On g" \
    --reason r --reopen-when "Prose." --affects g --check "test -e g" >/dev/null 2>&1
snap "$V" rec
printf 'z\n' >> "$V/g"; snap "$V" touchg
OUT="$(python3 -B "$REG_CLI" --root "$V" verify --changed HEAD~1 2>&1)"; RC=$?
expect_pass "--changed HEAD~1 runs the record anchored to g and not the ones on f" \
    bash -c '[[ "$1" == *"ADR-0010"* && "$1" != *"ADR-0001"* && $2 -eq 5 ]]' _ "$OUT" "$RC"
# A record's OWN file is in the diff when its `check:` was edited, and that is
# the commit most in need of running the check -- the command just changed.
# Selecting by `affects` alone skipped it unless an anchored file changed too.
OWN="$(python3 -B "$REG_CLI" --root "$V" new --kind decision --disposition accepted --title "Own check" \
    --reason r --reopen-when "Prose." --affects f --check "test -e nope" 2>/dev/null | awk '{print $1}')"
snap "$V" own
sed -i 's/^check: test -e nope$/check: test -e f/' "$V"/docs/adr/"$OWN"-*.md
snap "$V" editcheck
OUT="$(python3 -B "$REG_CLI" --root "$V" verify --changed HEAD~1 2>&1)"; RC=$?
expect_pass "--changed runs a record whose own check was edited, and not its unchanged neighbours on f" \
    bash -c '[[ -n "$3" && "$1" == *"$3"*"REOPEN"* && "$1" != *"ADR-0001"* && $2 -eq 5 ]]' _ "$OUT" "$RC" "$OWN"
# Untracked files are part of "what changed since REF" in the working tree,
# and `git diff` alone never lists them: a new file under an anchored glob, or
# a new record not yet `git add`ed, selected nothing.
printf 'u\n' > "$V/u1"
UREC="$(python3 -B "$REG_CLI" --root "$V" new --kind decision --disposition accepted --title "On u" \
    --reason r --reopen-when "Prose." --affects 'u*' --check "test -e u2" 2>/dev/null | awk '{print $1}')"
snap "$V" onu
printf 'new\n' > "$V/u2"
OUT="$(python3 -B "$REG_CLI" --root "$V" verify --changed HEAD 2>&1)"; RC=$?
expect_pass "--changed sees an untracked file under an anchored glob" \
    bash -c '[[ -n "$3" && "$1" == *"$3"*"REOPEN"* && $2 -eq 5 ]]' _ "$OUT" "$RC" "$UREC"
rm -f "$V/u2"
UNEW="$(python3 -B "$REG_CLI" --root "$V" new --kind decision --disposition accepted --title "Untracked record" \
    --reason r --reopen-when "Prose." --affects f --check "test -e f" 2>/dev/null | awk '{print $1}')"
OUT="$(python3 -B "$REG_CLI" --root "$V" verify --changed HEAD 2>&1)"; RC=$?
expect_pass "--changed sees a record that is not yet tracked" \
    bash -c '[[ -n "$3" && "$1" == *"$3"*"REOPEN"* && "$1" != *"ADR-0001"* ]]' _ "$OUT" "$RC" "$UNEW"
snap "$V" untrackedrec
OUT="$(python3 -B "$REG_CLI" --root "$V" verify --changed HEAD 2>&1)"; RC=$?
expect_pass "nothing changed since HEAD: exit 0 and a line saying so" bash -c '[[ $2 -eq 0 && "$1" == *"no record"* ]]' _ "$OUT" "$RC"
OUT="$(python3 -B "$REG_CLI" --root "$V" verify --changed HEAD --all 2>&1)"; RC=$?
expect_eq "--changed and --all together is a usage error" "2" "$RC"
# Every OTHER way of selecting nothing is a legitimate exit 0 -- so an id that
# resolves to no record has to be refused here, or a typo reports "nothing to
# do" in the same words as a clean run.
OUT="$(python3 -B "$REG_CLI" --root "$V" verify ADR-9999 2>&1)"; RC=$?
expect_pass "an id that resolves to no record is a usage error naming it" \
    bash -c '[[ $2 -eq 2 && "$1" == *"ADR-9999"* ]]' _ "$OUT" "$RC"
# Named ids are the third answer to "which records", and they used to win in
# silence: the dropped selector was never mentioned.
OUT="$(python3 -B "$REG_CLI" --root "$V" verify ADR-0001 --all 2>&1)"; RC=$?
expect_pass "ids with --all is a usage error, not ids winning silently" \
    bash -c '[[ $2 -eq 2 && "$1" == *"exclusive"* && "$1" != *"HOLDS"* ]]' _ "$OUT" "$RC"
OUT="$(python3 -B "$REG_CLI" --root "$V" verify ADR-0001 --changed HEAD~1 2>&1)"; RC=$?
expect_pass "ids with --changed is a usage error too" \
    bash -c '[[ $2 -eq 2 && "$1" == *"exclusive"* && "$1" != *"HOLDS"* ]]' _ "$OUT" "$RC"

# A registry root BELOW the git root is the layout where the two path
# vocabularies differ: `git diff --name-only` answers from the repository root
# (`sub/f`), an `affects` glob is written from the STORE root (`f`), and the
# intersection of the two was empty. Silently -- selecting no record is a
# legitimate exit 0 on every other path through `select`, so `--changed`
# reported "nothing anchored changed" over a diff full of anchored files.
# Fixed by `--relative`; pinned here because the fixtures above all put the two
# roots in the same directory, where the bug cannot appear.
S="$(mktemp -d "$SANDBOX_ROOT/sub.XXXXXX")"
git init -q -b main "$S" >/dev/null 2>&1
mkdir -p "$S/sub"
python3 -B "$REG_CLI" --root "$S/sub" init >/dev/null 2>&1
printf 'x\n' > "$S/sub/f"
python3 -B "$REG_CLI" --root "$S/sub" new --kind decision --disposition accepted \
    --title "On f" --reason r --reopen-when "Prose." --affects f --check "test -e f" >/dev/null 2>&1
printf 'verify: enabled\n' >> "$S/sub/.reg/config"
snap "$S" base
printf 'z\n' >> "$S/sub/f"; snap "$S" touchf
OUT="$(python3 -B "$REG_CLI" --root "$S/sub" verify --changed HEAD~1 2>&1)"; RC=$?
expect_pass "a registry root below the git root still selects the record anchored to the changed file" \
    bash -c '[[ $2 -eq 5 && "$1" == *"ADR-0001"*"REOPEN"* ]]' _ "$OUT" "$RC"

printf '\n=== --migrate is its own mode: no selector, and --apply needs it ===\n'
# These flags were declared before the migration half existed and refused with
# "not wired yet". Wired, the refusal that has to survive is a different one:
# `reg verify --migrate --all` reads two ways -- "list what would be split" and
# "run every check" -- and in this opted-in repository the wrong reading
# EXECUTES commands the caller never asked to run. A selector is a usage error
# rather than an ignored argument for the same reason ids-with---all is.
for sel in "--all" "--changed HEAD" "ADR-0001"; do
    # shellcheck disable=SC2086
    OUT="$(python3 -B "$REG_CLI" --root "$V" verify --migrate $sel 2>&1)"; RC=$?
    expect_pass "--migrate with $sel is a usage error, and runs nothing" \
        bash -c '[[ $2 -eq 2 && "$1" != *"HOLDS"* && "$1" != *"REOPEN"* ]]' _ "$OUT" "$RC"
done
# --apply alone would be a writing flag with no plan behind it.
OUT="$(python3 -B "$REG_CLI" --root "$V" verify --apply 2>&1)"; RC=$?
expect_pass "--apply without --migrate is a usage error, and writes nothing" \
    bash -c '[[ $2 -eq 2 && "$1" == *"--migrate"* && "$1" != *"HOLDS"* ]]' _ "$OUT" "$RC"

printf '\n=== --migrate splits the falsifier, and only with --apply ===\n'
# The worklist is the default because a split chosen by a marker search is a
# guess about where a sentence ends: a reader has to see all of them before any
# of them is written.
M="$(new_repo)"; printf 'x\n' > "$M/f"; snap "$M" base
mk_m() { python3 -B "$REG_CLI" --root "$M" new --kind decision --disposition accepted --title "$1" --reason r --affects f --reopen-when "$2" >/dev/null 2>&1; }
mk_m "Split me"    "The orphan count moves. Check with: test \$(ls | wc -l) -ne 3"
mk_m "Bare"        "grep -q marker f"
mk_m "Prose only"  "A fourth format appears."
mk_m "Has check"   "Prose."; sed -i 's/^reopen_when: .*/&\ncheck: test 1 -eq 2/' "$M"/docs/adr/ADR-0004-*.md
# Tracked BEFORE the worklist runs, or "the worklist wrote nothing" would be
# asserted about files git has never heard of -- true of a run that wrote every
# one of them, and of no run at all.
snap "$M" records
OUT="$(python3 -B "$REG_CLI" --root "$M" verify --migrate 2>&1)"; RC=$?
expect_eq "worklist exits 0" "0" "$RC"
expect_pass "the split candidate shows prose and command" \
    bash -c '[[ "$1" == *"ADR-0001"*"split"*"The orphan count moves."*"test \$(ls | wc -l) -ne 3"* ]]' _ "$OUT"
expect_pass "the bare command is listed as bare-command" bash -c '[[ "$1" == *"ADR-0002"*"bare-command"* ]]' _ "$OUT"
expect_pass "prose-only and already-split records are not candidates" \
    bash -c '[[ "$1" != *"ADR-0003"* && "$1" != *"ADR-0004"* ]]' _ "$OUT"
expect_pass "the worklist wrote nothing" bash -c 'cd "$1" && [[ -z "$(git status --porcelain docs)" ]]' _ "$M"
OUT="$(python3 -B "$REG_CLI" --root "$M" verify --migrate --apply 2>&1)"; RC=$?
expect_eq "apply exits 0" "0" "$RC"
F1="$(ls "$M"/docs/adr/ADR-0001-*.md)"; F2="$(ls "$M"/docs/adr/ADR-0002-*.md)"
expect_pass "split: reopen_when is the prose, check is the command" \
    bash -c 'grep -q "^reopen_when: The orphan count moves.$" "$1" && grep -q "^check: test \$(ls | wc -l) -ne 3$" "$1"' _ "$F1"
expect_pass "bare: check is the command, reopen_when is the honest sentence" \
    bash -c 'grep -q "^check: grep -q marker f$" "$1" && grep -q "^reopen_when: The check exits 0.$" "$1"' _ "$F2"
expect_pass "migrated records lint clean with no command-in-falsifier" \
    bash -c 'o=$(python3 -B "$2" --root "$1" lint 2>&1); [[ "$o" != *"command-in-falsifier"* ]] && python3 -B "$2" --root "$1" lint -q' _ "$M" "$REG"
OUT="$(python3 -B "$REG_CLI" --root "$M" verify --migrate 2>&1)"
expect_pass "a second worklist is empty" bash -c '[[ "$1" == *"nothing to migrate"* ]]' _ "$OUT"

printf '\n=== --jobs: concurrent, still echoed first, results in selection order ===\n'
J="$(new_repo)"; printf 'x\n' > "$J/f"
printf 'verify: enabled\n' >> "$J/.reg/config"
for i in 1 2 3 4; do mk_check "$J" "Sleeps $i" "sleep 1; test -e nope"; done
snap "$J" records
START=$(date +%s)
OUT="$(python3 -B "$REG_CLI" --root "$J" verify --all -j 4 --no-history 2>&1)"; RC=$?
ELAPSED=$(( $(date +%s) - START ))
expect_eq "four one-second checks, four jobs: exit 0" "0" "$RC"
expect_pass "...in well under the four seconds serial takes" test "$ELAPSED" -lt 4
expect_eq "every check echoed with its record id" "4" "$(grep -c '^ADR-000[1-4]  \$ sleep 1' <<<"$OUT")"
expect_eq "every outcome reported" "4" "$(grep -c '^ADR-000[1-4]  HOLDS$' <<<"$OUT")"
expect_pass "each echo precedes its own outcome" bash -c '
    for i in 1 2 3 4; do
        e=$(grep -n "^ADR-000$i  \\$" <<<"$1" | cut -d: -f1); o=$(grep -n "^ADR-000$i  HOLDS" <<<"$1" | cut -d: -f1)
        [[ -n "$e" && -n "$o" && "$e" -lt "$o" ]] || exit 1
    done' _ "$OUT"
OUT="$(python3 -B "$REG_CLI" --root "$J" verify --all -j 4 --json --no-history 2>/dev/null)"
expect_eq "--json lists them in selection order, not finishing order" "ADR-0001 ADR-0002 ADR-0003 ADR-0004" \
    "$(python3 -c 'import json,sys; print(" ".join(r["id"] for r in json.load(sys.stdin)))' <<<"$OUT")"
python3 -B "$REG_CLI" --root "$J" verify --all -j 0 >/dev/null 2>&1; RC=$?
expect_eq "-j 0 is a usage error" "2" "$RC"
printf 'verify_jobs: many\n' >> "$J/.reg/config"
OUT="$(python3 -B "$REG_CLI" --root "$J" verify --all 2>&1)"; RC=$?
expect_pass "an unreadable verify_jobs is refused by name, never run serially in silence" \
    bash -c '[[ $2 -ne 0 && "$1" == *"verify_jobs: '"'"'many'"'"' is not a positive whole number"* ]]' _ "$OUT" "$RC"

printf '\n=== history: a run can say what changed since the last one ===\n'
H="$(new_repo)"; printf 'x\n' > "$H/f"
printf 'verify: enabled\n' >> "$H/.reg/config"
mk_check "$H" "Flips" "test -e gate"
mk_check "$H" "Steady" "test -e nope"
snap "$H" records
OUT="$(python3 -B "$REG_CLI" --root "$H" verify --all 2>&1)"
expect_pass "the first run says there is nothing to compare with yet" \
    grep -q 'first run with history here' <<<"$OUT"
HIST="$(git -C "$H" rev-parse --path-format=absolute --git-common-dir)/reg/verify-last.json"
expect_pass "history lives in the git dir, not the tree" test -f "$HIST"
expect_eq "...so the working tree is untouched" "" "$(git -C "$H" status --porcelain)"
: > "$H/gate"
OUT="$(python3 -B "$REG_CLI" --root "$H" verify --all 2>&1)"; RC=$?
expect_eq "the flipped record reopens" "5" "$RC"
expect_pass "...and is named as changed, from what" grep -q '^changed: ADR-0001  HOLDS -> REOPEN' <<<"$OUT"
expect_pass "...while the steady one is not" bash -c '! grep -q "^changed: ADR-0002" <<<"$1"' _ "$OUT"
OUT="$(python3 -B "$REG_CLI" --root "$H" verify --all 2>&1)"
expect_pass "a run where nothing changed says so" grep -q 'no outcome changed since the last run' <<<"$OUT"
OUT="$(python3 -B "$REG_CLI" --root "$H" verify --all --json 2>/dev/null)"
expect_eq "--json carries the previous outcome" "REOPEN" \
    "$(python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["previous"]["outcome"])' <<<"$OUT")"
sed -i 's/^check: .*/check: test -e gate2/' "$H"/docs/adr/ADR-0001-*.md
OUT="$(python3 -B "$REG_CLI" --root "$H" verify ADR-0001 2>&1)"
expect_pass "a rewritten check is a new measurement, not a change of state" \
    bash -c '! grep -q "^changed:" <<<"$1"' _ "$OUT"
BEFORE="$(cat "$HIST")"
python3 -B "$REG_CLI" --root "$H" verify --all --no-history >/dev/null 2>&1
expect_eq "--no-history neither compares nor records" "$BEFORE" "$(cat "$HIST")"
NG="$(mktemp -d "$SANDBOX_ROOT/nogit.XXXXXX")"
python3 -B "$REG_CLI" --root "$NG" init >/dev/null 2>&1
printf 'x\n' > "$NG/f"; printf 'verify: enabled\n' >> "$NG/.reg/config"
mk_check "$NG" "Outside git" "test -e nope"
OUT="$(python3 -B "$REG_CLI" --root "$NG" verify --all 2>&1)"; RC=$?
expect_pass "outside git: the run still runs, and says no history is kept" \
    bash -c '[[ $2 -eq 0 && "$1" == *"ADR-0001  HOLDS"* && "$1" == *"no history kept"* ]]' _ "$OUT" "$RC"


printf '\n=== verify is never loaded by anything but reg verify ===\n'
expect_pass "build_parser and import reg do not import verify" \
    python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import reg; reg.build_parser(); sys.exit(1 if "reglib.verify" in sys.modules else 0)' "$REPO_ROOT"
# A RUNTIME pin, not a grep, and that is the whole point. The grep this
# replaced was `^`-anchored, so it could not see an indented lazy import --
# which is the idiom reg.py itself uses for this very module, and therefore the
# exact shape a future lint or hook would reach for. Driving the real entry
# points and reading `sys.modules` asks the question the rule is about: did
# running this command load the module that executes repository-supplied code?
#
# The last two assertions are the controls. Without them the probe would pass
# just as happily on a hook that returned nothing and on a `sys.modules` test
# that can never see anything -- a pin that cannot fail.
PROBE='import contextlib, io, sys
sys.path.insert(0, sys.argv[1])
import reg
root, payload = sys.argv[2], sys.argv[3]
def run(argv, stdin=None):
    if stdin is not None:
        sys.stdin = io.StringIO(stdin)
    buf = io.StringIO()
    try:
        with contextlib.redirect_stdout(buf):
            reg.main(argv)
    except SystemExit:
        pass
    return buf.getvalue()
run(["--root", root, "lint"])
assert "reglib.verify" not in sys.modules, "reg lint imported verify"
out = run(["--root", root, "hook"], payload)
assert "additionalContext" in out, "the hook answered nothing; the pin would hold vacuously"
assert "reglib.verify" not in sys.modules, "reg hook imported verify"
assert run(["--root", root, "verify", "--print-only"]), "verify printed nothing"
assert "reglib.verify" in sys.modules, "sys.modules cannot see the import this pin exists to catch"'
PL="$(python3 -c 'import json,sys; print(json.dumps({"hook_event_name":"PostToolUse","cwd":sys.argv[1],"tool_input":{"file_path":sys.argv[1]+"/f"}}))' "$V")"
expect_pass "reg lint and reg hook load verify nowhere; reg verify does" \
    python3 -B -c "$PROBE" "$REPO_ROOT" "$V" "$PL"
printf '\n=== process lifetime, output limits and identical checks ===\n'
B="$(new_repo)"
touch "$B/f"
printf 'verify: enabled\n' >> "$B/.reg/config"
mk_check "$B" "Child" "bash -c 'touch started; sleep 1; touch survived' & wait"
mk_check "$B" "Invalid bytes" "printf '\\377'; exit 1"
mk_check "$B" "Long line" "head -c 4194304 /dev/zero | tr '\\0' x; echo END; exit 1"
mk_check "$B" "Noisy timeout" "head -c 131072 /dev/zero | tr '\\0' x; echo END; sleep 5"
mk_check "$B" "Later" "exit 2"
OUT="$(python3 -B "$REG_CLI" --root "$B" verify ADR-0001 --timeout 0.4 2>&1)"; RC=$?
expect_eq "the sleeping child times out" 4 "$RC"
expect_pass "the child started before the timeout" test -e "$B/started"
sleep 1
expect_fail "a timed-out descendant cannot finish its work" test -e "$B/survived"
python3 -B "$REG_CLI" --root "$B" verify ADR-0002 ADR-0003 ADR-0004 ADR-0005 \
    --timeout 1 --json -j 2 > "$B/results"
expect_eq "bad bytes do not interrupt later measurements" 4 "$?"
expect_pass "replacement decoding, bounded tails on completion and timeout" \
    python3 -c 'import json,sys
a,b,c,d=json.load(open(sys.argv[1]))
assert a["outcome"]=="HOLDS" and "\ufffd" in a["output"]
assert b["outcome"]=="HOLDS" and c["exit"]=="timeout" and d["exit"]==2
for r in (b,c):
    assert r["output"].endswith("END") and len(r["output"]) < 17000' "$B/results"
for name in First Second; do mk_check "$B" "$name" 'echo ran >> log; exit 1'; done
for jobs in 1 2; do
    : > "$B/log"
    python3 -B "$REG_CLI" --root "$B" verify ADR-0006 ADR-0007 -j "$jobs" >/dev/null
    expect_eq "default independently runs both checks ($jobs)" 2 "$(grep -c ran "$B/log")"
    : > "$B/log"
    OUT="$(python3 -B "$REG_CLI" --root "$B" verify ADR-0006 ADR-0007 -j "$jobs" --reuse-identical --json)"
    expect_eq "one execution with reuse ($jobs)" 1 "$(grep -c ran "$B/log")"
    expect_pass "reuse retains both outcomes and history in order" python3 -c 'import json,sys
rows=json.load(sys.stdin)
assert [r["id"] for r in rows]==["ADR-0006","ADR-0007"]
assert all(r["previous"]["outcome"]==r["outcome"]=="HOLDS" for r in rows)' <<<"$OUT"
done
# The shell can exit first while a child still holds the output pipe.
mk_check "$B" "Inherited pipe" "(touch orphan-started; sleep 1; touch orphan-finished) & exit 0"
python3 -B "$REG_CLI" --root "$B" verify ADR-0008 --timeout 0.4 >/dev/null
expect_eq "inherited pipe still has a deadline" 4 "$?"
expect_pass "the child holding the pipe started" test -e "$B/orphan-started"
sleep 1
expect_fail "timed-out pipe holder was stopped" test -e "$B/orphan-finished"

printf '\n=== suite adapter preserves evaluation failures ===\n'
adapter="$TEST_DIR/check-suite.sh"
suite="$SANDBOX_ROOT/adapter.sh"
for pair in 0:1 1:0 2:2 127:127; do
    printf 'echo checked\nexit %s\n' "${pair%:*}" > "$suite"
    bash "$adapter" "$suite" checked >/dev/null
    expect_eq "suite exit ${pair%:*}" "${pair#*:}" "$?"
done
bash "$adapter" "$SANDBOX_ROOT/missing.sh" >/dev/null 2>&1
expect_eq "missing suite cannot reopen" 2 "$?"
printf 'echo checked\n' > "$suite"
expect_pass "missing assertion reopens" bash "$adapter" "$suite" absent

for invalid in 0 nan inf; do
    python3 -B "$REG_CLI" --root "$B" verify ADR-0001 --timeout "$invalid" >/dev/null 2>&1
    expect_eq "reject timeout $invalid" 2 "$?"
done
mkdir -p "$SANDBOX_ROOT/shim/mcp"
printf 'raise ImportError("missing SDK")\n' > "$SANDBOX_ROOT/shim/mcp/__init__.py"
PYTHONPATH="$SANDBOX_ROOT/shim" bash "$adapter" "$TEST_DIR/test_reg_mcp.sh" >/dev/null
expect_eq "missing SDK cannot count as a successful MCP measurement" 2 "$?"
test_summary
