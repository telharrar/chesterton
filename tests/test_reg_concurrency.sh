#!/usr/bin/env bash
# Description: `reg new` allocates a unique number under concurrency.
#
# The registry's id is a repo-wide counter and `Store.next_number` derives it
# by scanning. Two processes that scan before either writes both read the same
# maximum, and the write-once guard in `Store.write` cannot catch it: `os.link`
# refuses a duplicate FILENAME, and two records with different titles have
# different slugs, so both land.
#
# ADR-0272 and the general-product note answer the CLONE shape of this -- two
# machines, repaired by `reg renumber --collisions` behind a three-stage gate.
# This is the other shape: one worktree, several processes. It is what this
# repository actually produces, because it runs parallel subagents and the
# decision-registry skill tells each of them to run `reg new`.
#
# Measured before the fix, 2026-09-17, over two runs: six concurrent `reg new`
# produced six records carrying one or two distinct ids between them -- 6x0001
# in one run, 4x0001 + 2x0002 in the other. The width is the race itself.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"

REG="$REPO_ROOT/reg.py"
[[ -f "$REG" ]] || { printf 'missing: %s\n' "$REG"; exit 1; }

SANDBOX_ROOT="$(mktemp -d)"
# Python's tempfile, and every mktemp without a template, then lands here too.
export TMPDIR="$SANDBOX_ROOT/tmp"; mkdir -p "$TMPDIR"
cleanup() { rm -rf "$SANDBOX_ROOT"; return 0; }
trap cleanup EXIT
expect_pass "a temp directory Python makes lands in the sandbox (ADR-0236)" \
    bash -c '[[ "$(python3 -c "import tempfile; print(tempfile.mkdtemp())")" == "$1"/* ]]' _ "$SANDBOX_ROOT"

# A git repository, committed, with NO `reg init`. This is a supported
# registry: `find_repo_root` treats a git root as its own root and
# `Config.load` returns defaults, so `reg new` allocates here with no `.reg/`
# on disk. It is also the configuration the first version of this lock got
# wrong -- it locked `.reg/`, `os.open` failed, and the no-op was conceded.
bare_repo() {
    local d
    d="$(mktemp -d "$SANDBOX_ROOT/repo.XXXXXX")"
    mkdir -p "$d/src"
    printf 'x = 1\n' > "$d/src/loaders.py"
    git -C "$d" init -q .
    git -C "$d" config user.email t@example.invalid
    git -C "$d" config user.name  test
    git -C "$d" add -A
    git -C "$d" -c commit.gpgsign=false commit -qm init
    printf '%s' "$d"
}

new_repo() {
    local d
    d="$(bare_repo)"
    python3 -B "$REG_CLI" --root "$d" init >/dev/null 2>&1
    printf '%s' "$d"
}

ids_of() {  # ids_of <repo> [id-prefix]
    local repo="$1" prefix="${2-}"
    grep -h '^id:' "$repo"/docs/registry/"$prefix"*.md 2>/dev/null | sed 's/^id: //'
}

# N processes, started together, each allocating one record.
race() {  # race <repo> <n>
    local d="$1" n="$2" i
    for ((i = 1; i <= n; i++)); do
        python3 -B "$REG_CLI" --root "$d" new --kind fallback \
            --title "concurrent allocation probe number $i" \
            --disposition accepted --affects 'src/loaders.py' \
            --reason "r$i" --reopen-when "w$i" >/dev/null 2>&1 &
    done
    wait
}

printf '\n=== concurrent reg new ===\n'

RACE="$(new_repo)"
race "$RACE" 6

expect_eq "six concurrent reg new write six records" \
    "6" "$(find "$RACE/docs/registry" -name 'FLBK-*.md' | wc -l)"
expect_eq "and every id is distinct" \
    "6" "$(grep -h '^id:' "$RACE"/docs/registry/FLBK-*.md | sort -u | wc -l)"
expect_pass "so lint reports no duplicate-id" \
    bash -c 'python3 "$1" --root "$2" lint >/dev/null 2>&1' _ "$REG" "$RACE"

# The numbers must also be CONTIGUOUS from 1. A lock that serialised the writes
# but not the scans would give distinct-but-gappy ids (0001, 0001, 0002, ...),
# which this catches and the uniqueness assertion alone would not.
expect_eq "the six numbers are 0001..0006 with no gap" \
    "0001 0002 0003 0004 0005 0006" \
    "$(grep -h '^id:' "$RACE"/docs/registry/FLBK-*.md | sed 's/.*-//' | sort | tr '\n' ' ' | sed 's/ $//')"

# Serialising must not cost correctness in the ordinary single-process case.
printf '\n=== the lock is invisible to a lone caller ===\n'
SOLO="$(new_repo)"
expect_pass "a single reg new still succeeds" \
    bash -c 'python3 "$1" --root "$2" new --kind assumption --title "a lone allocation still works" \
             --disposition accepted --affects "src/loaders.py" --reason r --reopen-when w >/dev/null' \
    _ "$REG" "$SOLO"
expect_eq "and allocated 0001" \
    "id: ASMP-0001" "$(grep -h '^id:' "$SOLO"/docs/registry/ASMP-*.md)"

# A second caller must WAIT, not fail. A lock that refused on contention would
# turn a race into an error for the loser, which is worse than the collision.
printf '\n=== contention waits, it does not refuse ===\n'
WAIT_REPO="$(new_repo)"
race "$WAIT_REPO" 4
expect_eq "four contending callers all succeed" \
    "4" "$(find "$WAIT_REPO/docs/registry" -name 'FLBK-*.md' | wc -l)"

# A repository with no `.reg/` allocates just the same, so it must lock just
# the same. Measured 2026-09-17 with the lock on `.reg/`: six concurrent
# `reg new` here produced six records ALL claiming FLBK-0001 -- the defect
# fully intact, silently, in a supported configuration.
printf '\n=== a repo that was never `reg init`-ed locks too ===\n'
BARE="$(bare_repo)"
[[ -d "$BARE/.reg" ]] && printf 'FIXTURE BROKEN: %s has a .reg/\n' "$BARE"
expect_eq "the fixture really has no .reg/" "absent" \
    "$([[ -d "$BARE/.reg" ]] && printf 'present' || printf 'absent')"
race "$BARE" 6
expect_eq "six concurrent reg new write six records" \
    "6" "$(find "$BARE/docs/registry" -name 'FLBK-*.md' | wc -l)"
expect_eq "and every id is distinct" \
    "6" "$(ids_of "$BARE" 'FLBK-' | sort -u | wc -l)"
expect_eq "the six numbers are 0001..0006 with no gap" \
    "0001 0002 0003 0004 0005 0006" \
    "$(ids_of "$BARE" 'FLBK-' | sed 's/.*-//' | sort | tr '\n' ' ' | sed 's/ $//')"
expect_pass "so lint reports no duplicate-id" \
    bash -c 'python3 "$1" --root "$2" lint >/dev/null 2>&1' _ "$REG" "$BARE"

# --- the other two wrapped commands -------------------------------------
# `reg new` is not the only allocator. `importer.plan` keeps a source's own
# number only when it is FREE and falls back to `next_number` otherwise, and
# `renumber --collisions` allocates a free number for every duplicate it
# moves. Both were wrapped, so both are raced here rather than taken on trust.

printf '\n=== concurrent reg import ===\n'
IMP="$(new_repo)"
# Three seed records take 0001..0003, so every source below carries a number
# that is already TAKEN and `importer.plan` must fall back to `next_number`
# for it -- which is what puts `import` on the allocating path at all. The
# source numbers have to DIFFER from each other: `import` skips a source whose
# old number it has already recorded as a `legacy_id`, so three sources all
# numbered 0001 would leave two of them skipped and race nothing.
for i in 1 2 3; do
    python3 -B "$REG_CLI" --root "$IMP" new --kind fallback --title "a seed record holding 000$i" \
        --disposition accepted --affects 'src/loaders.py' --reason "r$i" --reopen-when "w$i" >/dev/null
done
for i in 1 2 3; do
    mkdir -p "$IMP/legacy_$i"
    cat > "$IMP/legacy_$i/000$i-source-$i.md" <<EOF
# $i. an imported decision from source $i

Date: 2026-01-0$i

## Status

Accepted

## Context

The number on this source is already taken in the target registry.

## Decision

So the importer has to allocate one, from source $i.
EOF
done
for i in 1 2 3; do
    python3 -B "$REG_CLI" --root "$IMP" import "legacy_$i" >/dev/null 2>&1 &
done
wait
expect_eq "three concurrent imports write three records" \
    "3" "$(find "$IMP/docs/adr" -name 'ADR-*.md' | wc -l)"
expect_eq "and every id across both directories is distinct" \
    "6" "$(grep -rh '^id:' "$IMP/docs/registry" "$IMP/docs/adr" | sort -u | wc -l)"
expect_eq "the three imports allocated 0004..0006" \
    "0004 0005 0006" \
    "$(grep -h '^id:' "$IMP"/docs/adr/ADR-*.md | sed 's/.*-//' | sort | tr '\n' ' ' | sed 's/ $//')"

printf '\n=== renumber --collisions racing reg new ===\n'
# The repair allocates a free number for the record it moves. An allocation
# running beside it is the one case where the loser can be handed the number
# the repair has just taken -- which is the comment on cmd_renumber's wrapper,
# asserted rather than assumed.
REN="$(new_repo)"
for i in 1 2; do
    python3 -B "$REG_CLI" --root "$REN" new --kind fallback --title "seed record number $i" \
        --disposition accepted --affects 'src/loaders.py' --reason "r$i" --reopen-when "w$i" >/dev/null
done
SEED="$(find "$REN/docs/registry" -name 'FLBK-0001-*.md')"
sed 's/^title: .*/title: a planted duplicate of 0001/' "$SEED" \
    > "$REN/docs/registry/FLBK-0001-a-planted-duplicate-of-0001.md"
expect_fail "the planted duplicate really is a duplicate" \
    bash -c 'python3 "$1" --root "$2" lint >/dev/null 2>&1' _ "$REG" "$REN"

python3 -B "$REG_CLI" --root "$REN" renumber --collisions >/dev/null 2>&1 &
# `race` ends in a bare `wait`, which reaps the repair above as well.
race "$REN" 3

expect_pass "the repair and three allocations leave no duplicate-id" \
    bash -c 'python3 "$1" --root "$2" lint >/dev/null 2>&1' _ "$REG" "$REN"
expect_eq "the section really produced six records" \
    "6" "$(ids_of "$REN" | wc -l)"
expect_eq "every id in the repo is distinct" \
    "$(ids_of "$REN" | wc -l)" "$(ids_of "$REN" | sort -u | wc -l)"

# --- the three degradations ---------------------------------------------
# `allocation_lock` promises never to raise. The flock branch is the one that
# can fire on a working machine (ENOLCK on an export with no lock daemon), and
# `main` catches three exception types, none of them OSError -- so an escape
# would surface as a traceback and leak the descriptor rather than degrade.
printf '\n=== a lock that cannot be taken degrades, it does not raise ===\n'
DEGRADE="$(python3 - "$REPO_ROOT" <<'PY'
import errno, fcntl, os, sys, tempfile
sys.path.insert(0, sys.argv[1])
from reglib import store

root = tempfile.mkdtemp()
fds = lambda: set(os.listdir("/proc/self/fd"))
real = fcntl.flock


def boom(fd, op):
    raise OSError(errno.ENOLCK, "No locks available")


before = fds()
fcntl.flock = boom
try:
    with store.allocation_lock(root):
        body = "entered"
except Exception as exc:
    body = "raised"
finally:
    fcntl.flock = real
leaked = len(fds() - before)

before = fds()
with store.allocation_lock(root):
    pass
leaked += len(fds() - before)

missing = type(store.allocation_lock(os.path.join(root, "nope"))).__name__
os.rmdir(root)
print(body, leaked, missing)
PY
)"
expect_eq "a raising flock still enters the block, leaks nothing, and concedes a no-op on an unopenable root" \
    "entered 0 _NullLock" "$DEGRADE"

test_summary
