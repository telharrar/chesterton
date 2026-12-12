#!/usr/bin/env bash
# Description: `reg pre-commit lint|render|scan` runs the hook reg ships with the
# reg that was invoked as its CLI, so a repository can gate on an installed reg
# with `language: system` and no second pin (ADR-0502).
#
# Run from the checkout here; tests/test_reg_wheel.sh runs it again from an
# installed wheel, where the hooks live under reglib/_data.
#
# What is pinned, and why each is silent when it breaks:
#   * the hook runs THE INVOKED reg: a hook resolving some other reg (PATH, a
#     sibling, a stale REG_BIN) gates the commit with code nobody chose, and
#     reports green. So the suite invokes a wrapper that logs, and looks.
#   * a REG_BIN already in the environment does not win: the invoked reg is the
#     explicit choice. Honoured, a stale one would make the lint hook refuse.
#   * the exit codes are the hooks': lint and render block, scan never does.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
REG="$REPO_ROOT/reg.py"

SANDBOX="$(mktemp -d)"
cleanup() { rm -rf "${SANDBOX:?}"; return 0; }
trap cleanup EXIT
export PYTHONDONTWRITEBYTECODE=1
unset REG_BIN

# A console-script stand-in that logs every call, so the suite can see which reg
# the hook ran. Not .py, so the hooks run it directly, as they would bin/reg.
LOG="$SANDBOX/calls.log"
WRAP="$SANDBOX/bin/reg"
mkdir -p "$SANDBOX/bin"
cat > "$WRAP" <<EOF
#!/usr/bin/env python3
import sys
with open("$LOG", "a") as log:
    log.write(" ".join(sys.argv[1:2]) + "\n")
sys.path.insert(0, "$REPO_ROOT")
import reg
sys.exit(reg.main())
EOF
chmod +x "$WRAP"

REPO="$SANDBOX/repo"
mkdir -p "$REPO/src"
printf 'x = 1\n' > "$REPO/src/a.py"
cd "$REPO" || exit 1
git init -q .
python3 -B "$REG_CLI" init >/dev/null 2>&1
python3 -B "$REG_CLI" new --kind fallback --title "Config falls back to defaults" \
    --affects 'src/a.py' --disposition accepted --reason r --reopen-when w >/dev/null 2>&1
git add -A >/dev/null && git -c user.name=t -c user.email=t@t commit -qm init

run() { "$WRAP" pre-commit "$@"; }

printf 'reg pre-commit lint\n'
: > "$LOG"
out="$(run lint 2>&1)"; rc=$?
expect_eq "a clean registry passes" "0" "$rc"
expect_pass "the hook ran the invoked reg" grep -qx 'lint' "$LOG"
out="$(env REG_BIN="$SANDBOX/no-such-reg" "$WRAP" pre-commit lint 2>&1)"; rc=$?
expect_eq "a stale REG_BIN in the environment does not win" "0" "$rc"
mv src/a.py src/b.py
out="$(run lint 2>&1)"; rc=$?
expect_eq "a dangling anchor blocks, naming it" "1|yes" \
    "$rc|$(grep -q 'src/a.py' <<<"$out" && echo yes)"
mv src/b.py src/a.py

printf 'reg pre-commit render\n'
printf 'render_targets:\n  - copilot\n' >> .reg/config
: > "$LOG"
out="$(run render 2>&1)"; rc=$?
expect_eq "stale rules files block" "1" "$rc"
expect_pass "...and are written" bash -c 'ls .github/instructions/*.instructions.md >/dev/null 2>&1'
expect_pass "...by the invoked reg" grep -qx 'render' "$LOG"
out="$(run render 2>&1)"; rc=$?
expect_eq "a current tree passes" "0" "$rc"
cp .reg/config "$SANDBOX/config.before"
printf '  - agents\n' >> .reg/config
printf '<!-- reg:index:begin -->\nmine\n' > AGENTS.md
out="$(run render 2>&1)"; rc=$?
expect_eq "a refusal from render --check blocks" "1" "$rc"
expect_pass "...reported as a failure, with reg's own words" \
    grep -q 'render --check` failed.*' <<<"$out"
expect_fail "...not as files out of date" grep -q 'out of date' <<<"$out"
rm AGENTS.md; cp "$SANDBOX/config.before" .reg/config

printf 'reg pre-commit scan\n'
printf 'try:\n    import json\nexcept Exception:\n    pass\n' > src/a.py
: > "$LOG"
out="$(run scan src/a.py 2>&1)"; rc=$?
expect_eq "findings never block" "0" "$rc"
expect_pass "the files reach the hook" grep -q 'except-pass' <<<"$out"
expect_pass "...and it scanned with the invoked reg" grep -qx 'scan' "$LOG"

printf 'outside a registry\n'
mkdir -p "$SANDBOX/plain" && cd "$SANDBOX/plain" && git init -q .
out="$(run lint 2>&1)"; rc=$?
expect_eq "no .reg/config is a silent pass" "0|" "$rc|$out"

printf 'arguments\n'
out="$(run nonesuch 2>&1)"; rc=$?
expect_eq "an unknown hook is a usage error" "2" "$rc"

test_summary
