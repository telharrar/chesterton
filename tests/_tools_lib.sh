#!/usr/bin/env bash
# Description: The setup the test_reg_tools*.sh suites share: reg, the one
# sandbox directory the EXIT trap removes, the copied `reg init` template, the
# fake-tool helpers and use_sandbox_path. Sourced after _test_lib.sh, with
# TEST_DIR and REPO_ROOT set.
#
# Its two assertions run in every suite that sources it: each suite builds its
# own sandbox and its own template, and either can go wrong on its own.
#
# One suite split in three (~30s each, against ~100s whole) so the parallel
# push does not wait on it. A part must never depend on state an earlier part
# set -- a variable, an export, a helper defined mid-suite: put it here.

REG="$REPO_ROOT/reg.py"
LIB="$REPO_ROOT"
[[ -f "$REG" ]] || { printf 'missing: %s\n' "$REG"; exit 1; }

# One parent directory, removed as a unit, never an array of paths: new_repo
# runs in a command substitution, so anything it registered would be lost with
# the subshell (ADR-0236).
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

# `reg init` is run once and copied: a real init per fixture cost ~60 ms each,
# 129 times. Safe only while init's output is the same wherever it is written,
# which the byte-identical check below pins.
REPO_TEMPLATE="$SANDBOX_ROOT/.template"
mkdir -p "$REPO_TEMPLATE"
python3 -B "$REG_CLI" --root "$REPO_TEMPLATE" init >/dev/null 2>&1

# A throwaway repo with an initialised registry and a bin/ of fake tools.
new_repo() {
    local d
    d="$(mktemp -d "$SANDBOX_ROOT/repo.XXXXXX")"
    mkdir -p "$d/src" "$d/bin"
    printf 'x = 1\n' > "$d/src/app.py"
    cp -a "$REPO_TEMPLATE/." "$d/"
    printf '%s' "$d"
}

expect_pass "sandboxes are created under the one directory the trap removes" \
    bash -c '[[ "$1" == "$2"/* ]]' _ "$(new_repo)" "$SANDBOX_ROOT"
expect_pass "a temp directory Python makes lands in the sandbox too (ADR-0236)" \
    bash -c '[[ "$(python3 -c "import tempfile; print(tempfile.mkdtemp())")" == "$1"/* ]]' _ "$SANDBOX_ROOT"

FRESH_INIT="$(mktemp -d "$SANDBOX_ROOT/freshinit.XXXXXX")"
python3 -B "$REG_CLI" --root "$FRESH_INIT" init >/dev/null 2>&1
expect_pass "the cached template is byte-identical to a real 'reg init'" \
    diff -r "$REPO_TEMPLATE" "$FRESH_INIT"

reg() { local d="$1"; shift; python3 -B "$REG_CLI" --root "$d" "$@"; }
reg_q() { local d="$1"; shift; python3 -B "$REG_CLI" --root "$d" "$@" >/dev/null 2>&1; }

# 0 when the command wrote to stderr, 1 when it was silent.
wrote_stderr() {
    local d="$1"; shift
    local err
    err="$(python3 -B "$REG_CLI" --root "$d" "$@" 2>&1 >/dev/null)"
    [[ -n "$err" ]]
}

# Capture stderr to a file so an assertion can look for a specific string in it.
stderr_to() {  # stderr_to <file> <repo> <args...>
    local out="$1" d="$2"; shift 2
    python3 -B "$REG_CLI" --root "$d" "$@" >/dev/null 2>"$out"
}

# A fake tool answering `--version` and `--help` and exiting 1 on anything else.
fake_tool() {  # fake_tool <repo> <name> <version banner> <help text>
    local f="$1/bin/$2"
    {
        printf '#!/usr/bin/env bash\ncase "$1" in\n'
        printf '  --version) printf "%%s\\n" %q ;;\n' "$3"
        printf '  --help)    printf "%%s\\n" %q ;;\n' "$4"
        printf '  *)         exit 1 ;;\nesac\n'
    } > "$f"
    chmod +x "$f"
}

# Point PATH at exactly ONE sandbox's bin/. Set absolutely, never prepended, so
# an earlier section's fake tools cannot satisfy a later section's assertion.
# New sections: call this, do not touch PATH yourself.
_ORIGINAL_PATH="$PATH"
use_sandbox_path() { export PATH="$1/bin:$_ORIGINAL_PATH"; }

# A do-nothing executable, so a fixture name RESOLVES on PATH: discover hides
# non-resolving names by default (ADR-0107).
stub_bin() {
    local d="$1" n; shift
    for n in "$@"; do
        printf '#!/usr/bin/env bash\nexit 0\n' > "$d/bin/$n"
        chmod +x "$d/bin/$n"
    done
}
