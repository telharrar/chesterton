#!/usr/bin/env bash
# Description: Record identity across clones -- `reg new` allocates against every
# ref it can see, and `reg renumber --collisions` repairs what still collides.
#
# Two clones of one bare remote, each allocating from max+1, is how six
# duplicate ids reached main on 2026-09-11 (ADR-0272). This suite builds exactly
# that shape and pins both halves of the fix: with `allocate_from: refs` the
# second clone skips the number the first one pushed, and with `local` it
# collides -- so the collision path stays testable for the repair command.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
REG="$REPO_ROOT/reg.py"
[[ -f "$REG" ]] || { printf 'missing: %s\n' "$REG"; exit 1; }
command -v git >/dev/null || { printf 'git is required for this suite\n'; exit 1; }

SANDBOX_ROOT="$(mktemp -d)"
cleanup() { rm -rf "${SANDBOX_ROOT:?}"; return 0; }
trap cleanup EXIT

# Identity per invocation, never global config (tests/test_reg_bench.sh, same reason).
G=(-c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null)
git_() { local d="$1"; shift; git "${G[@]}" -C "$d" "$@"; }
reg() { local d="$1"; shift; python3 -B "$REG_CLI" --root "$d" "$@"; }
reg_q() { reg "$@" >/dev/null 2>&1; }
mk() {  # mk <dir> <title> [flags...]
    local d="$1" title="$2"; shift 2
    reg "$d" new --kind decision --title "$title" --disposition accepted \
        --affects tool.sh --reason "because" --reopen-when "never" "$@"
}
# The notice assertions run `mk` inside `bash -c`, which inherits no shell
# function and would then assert over a `command not found` -- a negative test
# that passes vacuously and a positive one that can never pass.
export REG
export -f reg mk

new_pair() {  # new_pair <name> <allocate_from>  -> sets BARE, A, B
    local name="$1" mode="$2"
    BARE="$SANDBOX_ROOT/$name.git"; A="$SANDBOX_ROOT/$name-A"; B="$SANDBOX_ROOT/$name-B"
    # `-b main`: the bare HEAD has to name the branch these clones push,
    # or the second clone checks nothing out -- an empty work tree that
    # allocates 0001 under either mode, which is both assertions passing
    # or failing for a reason that has nothing to do with allocation.
    git init -q --bare -b main "$BARE"
    git "${G[@]}" clone -q "$BARE" "$A" 2>/dev/null
    printf '#!/usr/bin/env bash\necho one\n' > "$A/tool.sh"
    reg_q "$A" init
    printf 'allocate_from: %s\n' "$mode" >> "$A/.reg/config"
    mk "$A" "Seed record" >/dev/null 2>&1
    git_ "$A" add -A; git_ "$A" commit -qm "seed"; git_ "$A" push -q origin HEAD:main 2>/dev/null
    git "${G[@]}" clone -q "$BARE" "$B" 2>/dev/null
}

printf '\n=== allocation consults every ref ===\n'
new_pair refs refs
mk "$A" "Second on A" >/dev/null 2>&1
git_ "$A" add -A; git_ "$A" commit -qm "A: second"; git_ "$A" push -q origin HEAD:main 2>/dev/null
# B has NOT pulled. Under `refs` it fetches, sees ADR-0002 on origin/main, and allocates 0003.
GOT="$(mk "$B" "Second on B" 2>/dev/null | awk '{print $1}')"
expect_eq "B allocates past the number A pushed" "ADR-0003" "$GOT"
# Capture, then test: `! mk ... | grep -q` takes grep's status, so a `reg new`
# that FAILED would pass a "printed no notice" assertion (ADR-0144). A failure
# is folded into the captured text under the marker the test looks for.
OUT="$(mk "$B" "Third on B" 2>&1 >/dev/null)" || OUT="reg new: exited $? -- $OUT"
expect_pass "B printed no allocation notice" bash -c '[[ "$1" != *"reg new:"* ]]' _ "$OUT"

printf '\n=== allocation falls back, and says so ===\n'
new_pair local local
mk "$A" "Second on A" >/dev/null 2>&1
git_ "$A" add -A; git_ "$A" commit -qm "A: second"; git_ "$A" push -q origin HEAD:main 2>/dev/null
GOT="$(mk "$B" "Second on B" 2>/dev/null | awk '{print $1}')"
expect_eq "under allocate_from: local B collides, by design" "ADR-0002" "$GOT"
NOGIT="$SANDBOX_ROOT/nogit"; mkdir -p "$NOGIT"; printf 'x\n' > "$NOGIT/tool.sh"
reg_q "$NOGIT" init
expect_pass "outside git, refs mode allocates locally and prints the notice" \
    bash -c 'mk "$1" "No git here" 2>&1 >/dev/null | grep -q "^reg new: allocated from the local tree only (not a git work tree"' _ "$NOGIT"
expect_eq "and the record was still written" "1" "$(find "$NOGIT/docs" -name 'ADR-*.md' | wc -l)"
NOREMOTE="$SANDBOX_ROOT/noremote"; git init -q "$NOREMOTE"; printf 'x\n' > "$NOREMOTE/tool.sh"
reg_q "$NOREMOTE" init
# NO notice: with no remote the refs on disk are all the refs there are, so the
# walk is complete and nothing was degraded. This printed a line on every single
# `reg new` in a local-only repository until 2026-09-12 -- a permanent warning
# about nothing, which is how a warning stops being read. The notice below, for
# a git that is not there at all, is the one that still means something.
OUT="$(mk "$NOREMOTE" "No remote" 2>&1 >/dev/null)" || OUT="reg new: exited $? -- $OUT"
expect_pass "a repository with no remote scans its own refs and says nothing" \
    bash -c '[[ "$1" != *"reg new:"* ]]' _ "$OUT"
expect_eq "and the record was still written" "1" "$(find "$NOREMOTE/docs" -name 'ADR-*.md' | wc -l)"

# A REAL absence, not a stub that exits 127: `git not found` is reported from
# FileNotFoundError, so a fake git on PATH would exercise a different arm and
# assert nothing about the one this names. A directory holding only a python3
# symlink is a PATH the interpreter survives and git does not. The pipeline's
# `grep` runs in the outer shell, which still has a whole PATH.
NOBIN="$SANDBOX_ROOT/nobin"; mkdir -p "$NOBIN"; ln -s "$(command -v python3)" "$NOBIN/python3"
expect_pass "with no git on PATH the notice names git, not the work tree" \
    bash -c '( export PATH="$2"; mk "$1" "No git binary" ) 2>&1 >/dev/null | grep -q "^reg new: allocated from the local tree only (git not found)"' _ "$NOREMOTE" "$NOBIN"

printf '\n=== renumber --collisions: the pushed record survives, the other moves ===\n'
# B's side: a citation in a file B ADDED, a marker in code B added, and a
# citation in a file that predates the split (unattributable).
printf 'See ADR-0002 for the rule.\n' > "$B/NOTES-B.md"
printf '#!/usr/bin/env bash\n# @reg ADR-0002\necho b\n' > "$B/b_tool.sh"
printf 'ADR-0002 is cited here since the seed.\n' >> "$B/tool.sh"
git_ "$B" add -A; git_ "$B" commit -qm "B: second, notes, marker"
git_ "$B" fetch -q origin; git_ "$B" merge -q --no-edit origin/main 2>/dev/null || true
expect_fail "after the merge lint reports duplicate-id" reg_q "$B" lint
# Never `reg ... | grep` (ADR-0144). Under pipefail the pipeline's status is
# reg's, so the positive form fails whatever grep found and the negated form can
# never fail; and a `bash -c` wrapper does not inherit pipefail, so the same
# shape THERE reports grep's status and hides reg's failure instead. Capture the
# output and the status from one run, then grep the capture.
expect_pass "lint names the repair" \
    bash -c 'out=$(python3 -B "$1" --root "$2" lint 2>&1); grep -q "^run: reg renumber --collisions$" <<<"$out"' _ "$REG" "$B"
# The prose-budget baseline keys on the ID, and after the merge BOTH twins are
# `ADR-0002` -- so the entry is attributable only through the field itself:
# B's `reason` is over budget and A's is not. A renumber that left the entry
# behind would make the moved record a blocking `field-too-long-new`.
LONG_REASON="$(printf '%401s' '' | tr ' ' b)"
sed -i "s/^reason: because$/reason: $LONG_REASON/" "$B/docs/adr/ADR-0002-second-on-b.md"
printf 'ADR-0002 reason\n' > "$B/.reg/budget-baseline"
expect_pass "--dry-run prints the plan and moves nothing" \
    bash -c 'out=$(python3 -B "$1" --root "$2" renumber --collisions --dry-run) && grep -q "^0002: keep docs/adr/ADR-0002-second-on-a.md (on upstream)" <<<"$out" && grep -q "  move docs/adr/ADR-0002-second-on-b.md -> ADR-0003" <<<"$out" && [[ $(find "$2/docs" -name "ADR-0002-*.md" | wc -l) -eq 2 ]]' _ "$REG" "$B"
# Captured, not re-run: the repair is not idempotent -- a second invocation
# finds no collision and prints nothing to assert on.
COLL_OUT="$(python3 -B "$REG_CLI" --root "$B" renumber --collisions 2>&1)"; COLL_RC=$?
expect_eq "--collisions moves B's record to 0003" "0" "$COLL_RC"
expect_eq "exactly one ADR-0002 file is left" "1" "$(find "$B/docs" -name 'ADR-0002-*.md' | wc -l)"
expect_eq "and it is A's" "1" "$(grep -l 'Second on A' "$B"/docs/adr/ADR-0002-*.md | wc -l)"
expect_eq "no ADR-0002 file still holds B's record" "0" "$(grep -l 'Second on B' "$B"/docs/adr/ADR-0002-*.md | wc -l)"
expect_pass "B's record is now ADR-0003" bash -c 'grep -q "^id: ADR-0003$" "$1"/docs/adr/ADR-0003-*.md' _ "$B"
expect_pass "the citation in the file B added was rewritten" bash -c 'grep -q "ADR-0003" "$1/NOTES-B.md"' _ "$B"
expect_pass "the marker in code B added was rewritten" bash -c 'grep -q "@reg ADR-0003" "$1/b_tool.sh"' _ "$B"
expect_pass "the citation in the pre-split file was left and reported" \
    bash -c 'grep -q "ADR-0002 is cited" "$1/tool.sh" && grep -q "unresolved: tool.sh:" <<<"$2"' _ "$B" "$COLL_OUT"
expect_eq "the budget-baseline entry moved with the record" "ADR-0003 reason" \
    "$(grep -v '^#' "$B/.reg/budget-baseline" | grep -v '^[[:space:]]*$')"
expect_pass "lint reports no errors once the baseline entry moved too" \
    bash -c 'out=$(python3 -B "$1" --root "$2" lint 2>&1) && ! grep -q "^error" <<<"$out"' _ "$REG" "$B"
expect_pass "lint is clean after the repair" reg_q "$B" lint

printf '\n=== renumber --collisions mid-merge: the incoming record still wins ===\n'
# The `on upstream` tier read history for the commit that ADDED each twin, and
# mid-merge the incoming side has no such commit: its files are in the INDEX,
# reachable from MERGE_HEAD, not from HEAD. The tier saw zero candidates, fell
# through to the lexical tie-break, and on 2026-09-18 proposed moving a record
# already on origin/main while keeping the unpushed twin -- the inversion the
# tier exists to prevent. `--no-commit` is the same index state that a blocking
# `reg-lint` leaves behind, which is how this is reached for real: lint refuses
# the merge commit exactly when there is a collision to repair.
# Named so the LEXICAL tie-break picks the WRONG twin: `alpha-on-b` sorts
# before `zeta-on-a`, and both records carry today's `created:`, so every tier
# below `on upstream` lands on B's. Without that the fallback would happen to
# agree with the tier and only the printed reason would discriminate.
new_pair midmerge local
mk "$A" "Zeta on A" >/dev/null 2>&1
git_ "$A" add -A; git_ "$A" commit -qm "A: zeta"; git_ "$A" push -q origin HEAD:main 2>/dev/null
mk "$B" "Alpha on B" >/dev/null 2>&1
git_ "$B" add -A; git_ "$B" commit -qm "B: alpha"
git_ "$B" fetch -q origin
git_ "$B" merge -q --no-commit --no-ff origin/main >/dev/null 2>&1 || true
expect_pass "the merge is left uncommitted, as a blocked lint leaves it" \
    bash -c 'git -C "$1" rev-parse --quiet --verify MERGE_HEAD >/dev/null' _ "$B"
expect_fail "lint reports duplicate-id mid-merge" reg_q "$B" lint
expect_pass "the survivor is the record on origin/main, not the lexical winner" \
    bash -c 'out=$(python3 -B "$1" --root "$2" renumber --collisions --dry-run) && grep -q "^0002: keep docs/adr/ADR-0002-zeta-on-a.md (on upstream)" <<<"$out" && grep -q "  move docs/adr/ADR-0002-alpha-on-b.md -> ADR-0003" <<<"$out"' _ "$REG" "$B"
expect_pass "--collisions repairs it mid-merge" reg_q "$B" renumber --collisions
expect_pass "A's record kept 0002" bash -c 'grep -q "Zeta on A" "$1"/docs/adr/ADR-0002-*.md' _ "$B"
expect_pass "and B's moved to 0003" bash -c 'grep -q "Alpha on B" "$1"/docs/adr/ADR-0003-*.md' _ "$B"
expect_pass "lint is clean, so the merge can be committed" reg_q "$B" lint

printf '\n=== renumber --collisions: a twin whose adding commit IS a merge ===\n'
# `git log --diff-filter=A` shows no diff for a merge commit without
# --diff-merges, so a record created while resolving a merge -- which is
# exactly what the OTHER clone's collision repair produces -- had no findable
# introduction and the tier skipped it. Independent of the mid-merge case
# above: here B's merge is committed, and the blindness is entirely on A's side.
new_pair mergeadd local
git_ "$A" checkout -q -b side
printf 'side\n' > "$A/side.txt"; git_ "$A" add -A; git_ "$A" commit -qm "A: side"
git_ "$A" checkout -q main
printf 'main\n' > "$A/main.txt"; git_ "$A" add -A; git_ "$A" commit -qm "A: main"
git_ "$A" merge -q --no-commit --no-ff side >/dev/null 2>&1 || true
mk "$A" "Zeta on A" >/dev/null 2>&1
git_ "$A" add -A; git_ "$A" commit -qm "A: merge side, allocating 0002 in the merge"
git_ "$A" push -q origin HEAD:main 2>/dev/null
# The pin that makes this fixture mean what it says: if a future git starts
# reporting the add, this assertion fails and the case below is testing nothing.
expect_eq "the record's only adding commit is the merge, so history shows none" "0" \
    "$(git "${G[@]}" -C "$A" log --diff-filter=A --format=%H main -- 'docs/adr/ADR-0002-*.md' | grep -c .)"
mk "$B" "Alpha on B" >/dev/null 2>&1
git_ "$B" add -A; git_ "$B" commit -qm "B: alpha"
git_ "$B" fetch -q origin; git_ "$B" merge -q --no-edit origin/main >/dev/null 2>&1 || true
expect_pass "the merge committed, so only the merge-add blindness is in play" \
    bash -c '! git -C "$1" rev-parse --quiet --verify MERGE_HEAD >/dev/null 2>&1' _ "$B"
expect_pass "A's merge-added record is still recognised as on upstream" \
    bash -c 'out=$(python3 -B "$1" --root "$2" renumber --collisions --dry-run) && grep -q "^0002: keep docs/adr/ADR-0002-zeta-on-a.md (on upstream)" <<<"$out"' _ "$REG" "$B"
expect_pass "--collisions repairs it" reg_q "$B" renumber --collisions
expect_pass "A's record kept 0002" bash -c 'grep -q "Zeta on A" "$1"/docs/adr/ADR-0002-*.md' _ "$B"
expect_pass "lint is clean afterwards" reg_q "$B" lint

printf '\n=== renumber --collisions without git: the older record survives ===\n'
NG="$SANDBOX_ROOT/nogit-coll"; mkdir -p "$NG"; printf 'x\n' > "$NG/tool.sh"
reg_q "$NG" init
mk "$NG" "Older" --created 2026-01-01 >/dev/null 2>&1
mk "$NG" "Newer" --created 2026-06-01 >/dev/null 2>&1
mv "$NG"/docs/adr/ADR-0002-newer.md "$NG"/docs/adr/ADR-0001-newer.md
sed -i 's/^id: ADR-0002$/id: ADR-0001/' "$NG"/docs/adr/ADR-0001-newer.md
expect_pass "the plan says why without git" \
    bash -c 'out=$(python3 -B "$1" --root "$2" renumber --collisions --dry-run 2>&1); grep -q "keep docs/adr/ADR-0001-older.md (older created:)" <<<"$out"' _ "$REG" "$NG"
expect_pass "--collisions repairs it" reg_q "$NG" renumber --collisions
expect_pass "Newer is now ADR-0002" bash -c 'grep -q "^id: ADR-0002$" "$1"/docs/adr/ADR-0002-newer.md' _ "$NG"
expect_fail "path and number are still required without --collisions" reg_q "$NG" renumber
expect_fail "--collisions with a path is a usage error" reg_q "$NG" renumber --collisions docs/adr/x.md 9
# Ignoring --dry-run here MOVED the record the operator was asking about.
expect_fail "--dry-run without --collisions is a usage error" \
    reg_q "$NG" renumber docs/adr/ADR-0002-newer.md 9 --dry-run
expect_pass "and the record it named did not move" \
    bash -c 'test -f "$1/docs/adr/ADR-0002-newer.md"' _ "$NG"

printf '\n=== renumber --collisions: a loser it cannot move fails the run ===\n'
# A record whose filename disagrees with its `id:` line is refused by
# `renumber`. Letting that escape aborted a repair that may already have moved
# an earlier loser, as a traceback; and exiting 0 would tell
# `reg renumber --collisions && git commit` that the tree is repaired.
BT="$SANDBOX_ROOT/bad-twin"; mkdir -p "$BT"; printf 'x\n' > "$BT/tool.sh"
reg_q "$BT" init
mk "$BT" "Alpha" >/dev/null 2>&1
mk "$BT" "Beta" >/dev/null 2>&1
sed -i 's/^id: ADR-0002$/id: ADR-0001/' "$BT"/docs/adr/ADR-0002-beta.md
BT_OUT="$(python3 -B "$REG_CLI" --root "$BT" renumber --collisions 2>&1)"; BT_RC=$?
expect_eq "a loser that cannot be moved exits non-zero" "1" "$BT_RC"
expect_pass "and the run names it instead of raising" \
    bash -c 'grep -q "cannot move docs/adr/ADR-0002-beta.md: " <<<"$1"' _ "$BT_OUT"

printf '\n=== REG_ALLOCATE_FROM overrides the config ===\n'
# `reg bench` allocates inside a detached worktree of a repository whose config
# says `refs`. Editing that config to allocate locally would be a visible diff
# in the tree being measured, so the override is an environment variable, read
# AFTER the file.
new_pair override refs
# An unreachable remote is what makes the two modes tell each other apart from
# outside: `refs` fetches, fails, and owes the caller a line; `local` never
# looks, so silence is evidence the ref walk did not run.
git_ "$B" remote set-url origin "$SANDBOX_ROOT/gone.git"
OUT="$(mk "$B" "Refs mode still consults" 2>&1 >/dev/null)" || OUT="reg new: exited $? -- $OUT"
expect_pass "without the override the refs walk runs and reports the failed fetch" \
    bash -c '[[ "$1" == *"reg new: refs scanned without a fresh fetch"* ]]' _ "$OUT"
OUT="$(REG_ALLOCATE_FROM=local mk "$B" "Allocated locally" 2>&1 >/dev/null)" \
    || OUT="reg new: exited $? -- $OUT"
expect_pass "with REG_ALLOCATE_FROM=local, reg new consults no ref and prints no notice" \
    bash -c '[[ "$1" != *"reg new:"* ]]' _ "$OUT"
expect_eq "and the record was written" "1" \
    "$(find "$B/docs" -name 'ADR-0003-allocated-locally.md' | wc -l)"
# Lower-cased before it is compared, exactly as the file value is: an operator
# who exports the variable in caps gets the mode, not a note about a typo.
OUT="$(REG_ALLOCATE_FROM=LOCAL mk "$B" "Upper case override" 2>&1 >/dev/null)" \
    || OUT="reg new: exited $? -- $OUT"
expect_pass "REG_ALLOCATE_FROM=LOCAL selects the same mode, spelled louder" \
    bash -c '[[ "$1" != *"reg new:"* ]]' _ "$OUT"
expect_eq "and it too wrote its record" "1" \
    "$(find "$B/docs" -name 'ADR-0004-upper-case-override.md' | wc -l)"

printf '\n=== an unknown REG_ALLOCATE_FROM is noted, and changes nothing ===\n'
# A note, not a refusal, exactly as an unknown value in the file is: this runs
# on every allocation, and a typo in an allocation policy must not be the thing
# that stops a record being written. The remote is REACHABLE here so the number
# itself says which mode governed -- `refs` sees the 0002 A pushed and skips it.
new_pair unknown refs
mk "$A" "Second on A" >/dev/null 2>&1
git_ "$A" add -A; git_ "$A" commit -qm "A: second"; git_ "$A" push -q origin HEAD:main 2>/dev/null
OUT="$(REG_ALLOCATE_FROM=sideways mk "$B" "Unknown override" 2>&1 >/dev/null)" \
    || OUT="reg new: exited $? -- $OUT"
expect_pass "the ignored value is named on stderr" \
    bash -c '[[ "$1" == *"REG_ALLOCATE_FROM"* ]]' _ "$OUT"
# Not merely "a record exists": 0003 is the number only a ref walk hands out,
# so this fails if the unknown value quietly selected `local` -- and if the note
# had killed `reg new`, there would be no record to find at all.
expect_eq "and the config's refs still governed the number" "1" \
    "$(find "$B/docs" -name 'ADR-0003-unknown-override.md' | wc -l)"

printf '\n=== the override is transient: it never reaches a config reg writes ===\n'
# One `Config` both reads the effective policy and builds the config `reg init`
# serialises, so an exported override reached `dump()` and was written out as a
# checked-in `allocate_from: local` -- the exact diff this feature exists to
# avoid, arriving through the feature itself. `dump()` serialises the FILE's
# value, never the override; `reg init --force` goes through the same line.
OVINIT="$SANDBOX_ROOT/ovinit"; mkdir -p "$OVINIT"; printf 'x\n' > "$OVINIT/tool.sh"
REG_ALLOCATE_FROM=local reg_q "$OVINIT" init
expect_eq "reg init under the override writes no active allocate_from key" "0" \
    "$(grep -c '^allocate_from:' "$OVINIT/.reg/config")"
expect_pass "and the commented template line still documents both" \
    bash -c 'grep -q "^# allocate_from: refs .*REG_ALLOCATE_FROM" "$1/.reg/config"' _ "$OVINIT"

test_summary
