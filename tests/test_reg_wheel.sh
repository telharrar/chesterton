#!/usr/bin/env bash
# Description: reg installs as a wheel, and the installed CLI carries everything
# it reads from its own tree (ADR-0486).
#
# A checkout keeps patterns/, langsets/, toolsets/ and bench/ beside reg.py and
# every other suite runs it that way, so none of them can notice a wheel that
# left one out: the CLI imports cleanly, `--help` works, and the missing data
# shows up later as a scan that finds nothing or a `reg bench` with no tasks.
# This suite builds the wheel, installs it with `uv tool install` into a
# sandbox -- the command the README gives -- and runs it from a repository
# outside this checkout, where the sibling directories cannot be reached.
#
# Needs uv, which builds the wheel and installs it. Without it the suite FAILS
# rather than skipping: a skipped packaging test reads as a passing one.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"

if ! command -v uv >/dev/null 2>&1; then
    printf 'FAIL uv is not on PATH; this suite builds and installs the wheel with it\n'
    exit 1
fi

SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT
# The hook's state and error log, which otherwise land in the user's own.
export XDG_RUNTIME_DIR="$SANDBOX/run"; mkdir -m 700 "$XDG_RUNTIME_DIR"
# The tool environment and its `reg` both land in the sandbox, never in the
# caller's ~/.local.
export UV_TOOL_DIR="$SANDBOX/tools" UV_TOOL_BIN_DIR="$SANDBOX/bin"
export PYTHONDONTWRITEBYTECODE=1
# The shipped sets must be the ones read; these would override them.
unset REG_LANGSETS_DIR REG_TOOLSETS_DIR REG_BIN

printf 'build and install\n'
# Without --wheel, uv builds the sdist and then the wheel FROM it, so a shipped
# directory the sdist leaves out is missing from the wheel too.
expect_pass "uv builds an sdist, and a wheel from it" \
    uv build --out-dir "$SANDBOX/dist" "$REPO_ROOT"
wheel="$(find "$SANDBOX/dist" -name '*.whl' | head -n 1)"
if [[ -z "$wheel" ]]; then
    printf '  FAIL no wheel was built; nothing further can be checked\n'
    exit 1
fi
# The distribution is chestertons-fence, and its CLI module is chestertons_fence, never
# a top-level `reg`: PyPI's unrelated `reg` installs a module of that name, and in a
# shared environment whichever landed second would break the other (ASMP-0487).
expect_pass "the wheel is the chestertons-fence distribution" \
    bash -c 'case "$(basename "$1")" in chestertons_fence-*.whl) ;; *) exit 1 ;; esac' _ "$wheel"
top="$(python3 -c '
import sys, zipfile
names = zipfile.ZipFile(sys.argv[1]).namelist()
print(" ".join(sorted({n.split("/")[0] for n in names if not n.split("/")[0].endswith(".dist-info")})))' "$wheel")"
expect_eq "the wheel installs chestertons_fence.py and reglib, and no top-level reg" \
    "chestertons_fence.py reglib" "$top"
# python3 as PATH has it, so the floor CI leg installs onto the floor.
expect_pass "uv tool install puts it on a PATH" \
    uv tool install --python "$(command -v python3)" "$wheel"
REG="$SANDBOX/bin/reg"
TOOL_PY="$(find "$UV_TOOL_DIR" -path '*/bin/python3' | head -n 1)"
expect_pass "the console script exists" test -x "$REG"

# Everything below runs from a repository that is not this checkout.
WORK="$SANDBOX/work"
mkdir -p "$WORK/src"
cd "$WORK" || exit 1
git init -q .

printf 'the installed CLI\n'
want_version="$(sed -n 's/^__version__ = "\(.*\)"$/\1/p' "$REPO_ROOT/reg.py")"
got_version="$("$REG" --version 2>&1 | awk '{print $2}')"
expect_eq "reports the checkout's __version__" "$want_version" "$got_version"
expect_pass "reg init" "$REG" init
expect_pass "reg init wrote .reg/config" test -f .reg/config
expect_pass "reg lint --self-test" "$REG" lint --self-test

# The langsets are what `scan` matches with: without them it reports nothing.
printf 'try:\n    import json\nexcept Exception:\n    pass\n' > src/a.py
scan_out="$("$REG" scan src/a.py 2>&1)"
if grep -q 'except-pass' <<<"$scan_out"; then
    printf '  ok scan finds the swallowed exception with the shipped langsets\n'; PASS=$((PASS + 1))
else
    printf '  FAIL scan found nothing in src/a.py\n      got: %s\n' "$scan_out"; FAIL=$((FAIL + 1))
fi

# Each shipped directory, as the installed CLI resolves it: present, outside
# this checkout, and byte-identical to the checkout's copy.
printf 'shipped data\n'
resolved="$("$TOOL_PY" -B -c '
import chestertons_fence as reg
from reglib import langset, tools
print("patterns", reg.PATTERNS_DIR)
print("langsets", langset.langsets_dir())
print("toolsets", tools.toolsets_dir())
print("bench/tasks", reg.BENCH_TASKS_DIR)
from reglib import shipped
print("skills", shipped.shipped_dir("skills"))
print("integrations", shipped.shipped_dir("integrations"))
print("hooks", shipped.shipped_dir("hooks"))
from reglib import bench
print("bench-reg.py", bench.REG_PY)
from reglib.harness import base
print("harness-reg.py", base.REG_PY)
' 2>&1)"

# `reg bench` drives each cell with `python3 -B <REG_PY>`, and each harness wires
# its hook to the same file. In a checkout that is reg.py beside reglib/; the wheel
# installs it as chestertons_fence.py there instead.
for which in bench-reg.py harness-reg.py; do
    path="$(awk -v n="$which" '$1 == n {print $2}' <<<"$resolved")"
    expect_eq "$which is the installed chestertons_fence.py" "chestertons_fence.py" "$(basename "$path")"
    expect_pass "$which exists" test -f "$path"
    expect_eq "$which drives the installed copy, not the checkout's" \
        "" "$(case "$path" in "$REPO_ROOT"/*) echo "$path" ;; esac)"
done
for name in patterns langsets toolsets bench/tasks skills integrations hooks; do
    dir="$(awk -v n="$name" '$1 == n {print $2}' <<<"$resolved")"
    if [[ -z "$dir" ]]; then
        printf '  FAIL %s: the installed reg did not resolve it\n      got: %s\n' "$name" "$resolved"
        FAIL=$((FAIL + 1)); continue
    fi
    case "$dir" in
        "$REPO_ROOT"/*) printf '  FAIL %s resolves into the checkout: %s\n' "$name" "$dir"
                        FAIL=$((FAIL + 1)); continue ;;
    esac
    expect_pass "$name ships whole" diff -r -x __pycache__ "$REPO_ROOT/$name" "$dir"
done

# `reg setup claude` from the installed CLI (TODO-0488): the links point into
# the installed package, REG_BIN names the console script, and the command it
# wires delivers a record -- which takes the hook running a console script
# directly (TODO-0490), since python3 cannot read one.
printf 'reg setup claude, from the wheel
'
CFG="$SANDBOX/claude"
expect_pass "reg setup claude succeeds" env CLAUDE_CONFIG_DIR="$CFG" "$REG" setup claude
hook_target="$(readlink "$CFG/reg-hook.sh")"
expect_pass "the hook links into the installed package" test -f "$hook_target"
expect_eq "...not into the checkout" "" \
    "$(case "$hook_target" in "$REPO_ROOT"/*) echo "$hook_target" ;; esac)"
expect_pass "the skill links resolve" test -f "$CFG/skills/decision-registry/SKILL.md"
cmd="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["hooks"]["PostToolUse"][0]["hooks"][0]["command"])' "$CFG/settings.json")"
expect_eq "REG_BIN names the console script" "env REG_BIN='$REG' bash '$CFG/reg-hook.sh'" "$cmd"
"$REG" new --kind fallback --title "Config falls back to defaults" --affects 'src/a.py' \
    --disposition accepted --reason "r" --reopen-when "w" >/dev/null 2>&1
payload="$(printf '{"hook_event_name":"PostToolUse","tool_input":{"file_path":"%s"}}' "$WORK/src/a.py")"
out="$(printf '%s' "$payload" | env -u REG_BIN PATH=/usr/bin:/bin bash -c "$cmd" 2>/dev/null)"
expect_pass "the wired hook delivers the record through the console script" \
    grep -q 'Config falls back to defaults' <<<"$out"
# --mod (ADR-0516): the mod ships in the wheel and links into it.
expect_pass "reg setup claude --mod succeeds" env CLAUDE_CONFIG_DIR="$CFG" "$REG" setup claude --mod
mod_target="$(readlink "$CFG/reg-hover")"
expect_pass "the mod links into the installed package, manifest and all" \
    test -f "$mod_target/.claude-plugin/plugin.json"
expect_eq "...not into the checkout" "" \
    "$(case "$mod_target" in "$REPO_ROOT"/*) echo "$mod_target" ;; esac)"

# `reg setup skills` from the installed CLI (ADR-0501): the links point into
# the installed package, which is what lets a consumer drop its checkout.
printf 'reg setup skills, from the wheel\n'
AGENT="$SANDBOX/agent/skills"
expect_pass "reg setup skills succeeds" "$REG" setup skills "$AGENT"
skill_target="$(readlink "$AGENT/decision-registry")"
expect_pass "the skill links into the installed package" test -f "$skill_target/SKILL.md"
expect_eq "...not into the checkout" "" \
    "$(case "$skill_target" in "$REPO_ROOT"/*) echo "$skill_target" ;; esac)"
expect_pass "both skills resolve" test -f "$AGENT/reg-curate-docs/SKILL.md"

# `reg setup codex` from the installed CLI (ADR-0504): the hook links into the
# installed package, and the wired command reads a Codex apply_patch payload.
printf 'reg setup codex, from the wheel\n'
CX="$SANDBOX/codex"
expect_pass "reg setup codex succeeds" env CODEX_HOME="$CX" "$REG" setup codex
cx_target="$(readlink "$CX/reg-hook.sh")"
expect_pass "the hook links into the installed package" test -f "$cx_target"
expect_eq "...not into the checkout" "" \
    "$(case "$cx_target" in "$REPO_ROOT"/*) echo "$cx_target" ;; esac)"
cx_cmd="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["hooks"]["PostToolUse"][0]["hooks"][0]["command"])' "$CX/hooks.json")"
cx_payload="$(python3 -c 'import json,sys; print(json.dumps({"hook_event_name": "PostToolUse", "session_id": "wheel-codex", "tool_name": "apply_patch", "tool_input": {"command": "*** Begin Patch\n*** Update File: " + sys.argv[1] + "\n@@\n+z = 1\n*** End Patch"}}))' "$WORK/src/a.py")"
out="$(printf '%s' "$cx_payload" | env -u REG_BIN PATH=/usr/bin:/bin bash -c "$cx_cmd" 2>/dev/null)"
expect_pass "the wired hook delivers the record for a file Codex patched" \
    grep -q 'Config falls back to defaults' <<<"$out"

# `reg pre-commit` from the installed CLI (ADR-0502): the shipped hook runs,
# from the installed package, with the console script as its CLI -- even with a
# REG_BIN in the environment that names nothing, which the hook would refuse.
printf 'reg pre-commit, from the wheel\n'
out="$(env REG_BIN="$SANDBOX/no-such-reg" "$REG" pre-commit lint 2>&1)"; rc=$?
expect_eq "reg pre-commit lint passes a clean registry" "0" "$rc"
mv src/a.py src/b.py
out="$("$REG" pre-commit lint 2>&1)"; rc=$?
expect_eq "...and blocks a dangling anchor, naming it" "1|yes" \
    "$rc|$(grep -q 'src/a.py' <<<"$out" && echo yes)"
mv src/b.py src/a.py

test_summary
