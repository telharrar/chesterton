#!/usr/bin/env bash
# Description: The setup the test_reg_records*.sh suites share: reg, the one
# sandbox directory the EXIT trap removes, the copied `reg init` template, and
# the helpers built on them. Sourced after _test_lib.sh, with TEST_DIR and
# REPO_ROOT set.
#
# Its two assertions run in every suite that sources it: each suite builds its
# own sandbox and its own template, and either can go wrong on its own.
#
# One suite split in three (~30s each, against ~100s whole) so the parallel
# push does not wait on it. A part must never depend on state an earlier part
# set -- a variable, an export, a helper defined mid-suite: put it here.

REG="$REPO_ROOT/reg.py"
[[ -f "$REG" ]] || { printf 'missing: %s\n' "$REG"; exit 1; }
# Exported for the python heredocs in these suites, which import reglib from it.
export REPO_ROOT

# One parent directory, removed as a unit -- NOT an array of paths.
#
# The array version leaked every sandbox it ever made. `new_repo` is called as
# `REPO="$(new_repo)"`, and a command substitution is a SUBSHELL: the
# `SANDBOXES+=("$d")` inside it appended to a copy that died with the subshell,
# so the parent's array stayed empty and the EXIT trap removed nothing. It was
# silent because the suite passed either way -- the only symptom was ~2800
# directories and 94 MB of fixture repos accumulating in a shared /tmp.
#
# Rooting every sandbox under one directory removes the class rather than this
# instance: nothing has to be remembered, registered, or survive a subshell, and
# a helper added later is cleaned up whether or not its author knew about any of
# this.
SANDBOX_ROOT="$(mktemp -d)"
# Python's tempfile, and every mktemp without a template, then lands here too.
export TMPDIR="$SANDBOX_ROOT/tmp"; mkdir -p "$TMPDIR"
# And the hook's state and error log, which otherwise land in the user's own.
export XDG_RUNTIME_DIR="$SANDBOX_ROOT/run"; mkdir -m 700 "$XDG_RUNTIME_DIR"
cleanup() {
    rm -rf "$SANDBOX_ROOT"
    return 0
}
trap cleanup EXIT

# `reg init` writes the same skeleton wherever it is written -- nothing in
# .reg/config or the two README.md files names its own root -- so the fixture
# pays for it ONCE and copies the result. It was ~60 ms of python startup per
# call, and `new_repo` is called 68 times in this file alone.
#
# The shortcut is checked rather than assumed, immediately below: an init that
# started embedding its root, or writing a file this copy misses, would
# otherwise weaken every test built on this fixture without failing one.
REPO_TEMPLATE="$SANDBOX_ROOT/.template"
mkdir -p "$REPO_TEMPLATE"
python3 -B "$REG_CLI" --root "$REPO_TEMPLATE" init >/dev/null 2>&1

# A throwaway repo with two source files and an initialised registry.
new_repo() {
    local d
    d="$(mktemp -d "$SANDBOX_ROOT/repo.XXXXXX")"
    mkdir -p "$d/src"
    printf 'def parse_panel(path):\n    return set()\n' > "$d/src/loaders.py"
    printf 'x = 1\n'                                    > "$d/src/other.py"
    cp -a "$REPO_TEMPLATE/." "$d/"
    printf '%s' "$d"
}

# The one property the leak had no other symptom for: a sandbox must land under
# the directory the trap removes. `new_repo` is called in a command
# substitution, so anything it REGISTERS is registered in a subshell and lost --
# the suite passes identically either way, and the only evidence was directories
# accumulating in /tmp. Asserted here because nothing else can notice.
expect_pass "sandboxes are created under the one directory the trap removes" \
    bash -c '[[ "$1" == "$2"/* ]]' _ "$(new_repo)" "$SANDBOX_ROOT"
expect_pass "a temp directory Python makes lands in the sandbox too (ADR-0236)" \
    bash -c '[[ "$(python3 -c "import tempfile; print(tempfile.mkdtemp())")" == "$1"/* ]]' _ "$SANDBOX_ROOT"

# The one thing the copy could get wrong with no other symptom: a template that
# no longer matches what `reg init` actually writes.
FRESH_INIT="$(mktemp -d "$SANDBOX_ROOT/freshinit.XXXXXX")"
python3 -B "$REG_CLI" --root "$FRESH_INIT" init >/dev/null 2>&1
expect_pass "the cached template is byte-identical to a real 'reg init'" \
    diff -r "$REPO_TEMPLATE" "$FRESH_INIT"

reg() { local d="$1"; shift; python3 -B "$REG_CLI" --root "$d" "$@"; }
reg_q() { local d="$1"; shift; python3 -B "$REG_CLI" --root "$d" "$@" >/dev/null 2>&1; }

mk() {  # mk <dir> <kind> <title> <disposition> [extra flags...]
    local d="$1" kind="$2" title="$3" disp="$4"; shift 4
    reg "$d" new --kind "$kind" --title "$title" --disposition "$disp" "$@"
}

# Run one expression against the reg libraries, with reglib importable. The
# suites cannot import them any other way: `reg.py` ends in a main() dispatch
# and the package is deliberately not installable.
reglib() { python3 -c "import sys; sys.path.insert(0, '$REPO_ROOT'); $*"; }
