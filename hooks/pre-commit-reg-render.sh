#!/usr/bin/env bash
# Description: pre-commit FIXER for the rendered rules files. Regenerates any
# file that is stale, missing or orphaned, then fails the commit with the list
# so the operator stages them and commits again.
#
# WHY A FIXER RATHER THAN A CHECK
# -------------------------------
# The rendered tree is a deterministic function of the live records (ADR-0274):
# there is exactly one correct content for every file, and no judgement to make
# about what it should be. A check can only ever tell you to run the command it
# just decided you needed, which is the shape `reg render --check` already had
# inside pre-commit-reg-lint.sh. Writing the files is the same class of act as
# end-of-file-fixer trimming a newline.
#
# It still EXITS 1 when it wrote anything, and that is deliberate. A fixer that
# silently repaired the tree would leave the regenerated files unstaged, so the
# commit would land with the stale versions -- which is the exact drift the gate
# exists to stop, arrived at more quietly. Failing is what puts them in front of
# the operator; pre-commit would report "files were modified by this hook" in any
# case, and the banner below says which files and why.
#
# THIS DOES NOT REPLACE THE CHECK IN pre-commit-reg-lint.sh. That one stays: a
# repository that adopts `id: reg-lint` alone must not silently lose the gate
# because this hook exists. Where both are configured, list this one FIRST --
# pre-commit runs hooks in file order, so the tree is current by the time lint
# looks and lint's own check says nothing.
#
# SHIPPED WITH THE CLI -- see pre-commit-reg-lint.sh for the CLI resolution order,
# and for why the CLI beside this hook outranks one on PATH.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

# Third copy of this resolver in this directory, and the duplication is
# recorded rather than papered over (TODO-0354). The three hooks deliberately
# differ in what they do when it FAILS -- lint blocks, scan shrugs, this one
# blocks -- so the shared part is only the lookup order itself.
_reg_bin() {
    local c
    [[ -n "${REG_BIN:-}" && -f "$REG_BIN" ]] && { printf '%s' "$REG_BIN"; return 0; }
    c="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/reg.py"
    [[ -f "$c" ]] && { printf '%s' "$c"; return 0; }
    c="$(command -v reg 2>/dev/null || true)"
    [[ -n "$c" && -x "$c" ]] && { printf '%s' "$c"; return 0; }
    return 1
}

# Run the resolved CLI. A `.py` file goes through `python3 -B`, which keeps
# __pycache__ out of the tree being checked. Anything else -- a pipx console
# script, a shell wrapper, a `reg` symlink to reg.py -- is a program in its own
# right, and handing it to python3 parses it as Python: a wrapper fails with a
# SyntaxError the hook reports as a registry failure (TODO-0439). So it runs
# directly, with PYTHONDONTWRITEBYTECODE=1 standing in for -B. Kept identical
# across the three hooks, with the resolver above (TODO-0354).
_reg() {
    case "$REG" in
        *.py) python3 -B "$REG" "$@" ;;
        *)    PYTHONDONTWRITEBYTECODE=1 "$REG" "$@" ;;
    esac
}

# No registry here is not a failure; reg is opt-in per project. Tested first so
# a repo that does not use reg never sees a word about a missing CLI.
[[ -f ".reg/config" ]] || exit 0

# An explicit override that cannot be honoured is a fault, not a fallback --
# the same rule pre-commit-reg-lint.sh states at length. This hook WRITES, so
# honouring the wrong CLI here does not merely misreport, it renders the tree
# with a different renderer.
if [[ -n "${REG_BIN:-}" && ! -f "$REG_BIN" ]]; then
    echo "reg-render: REG_BIN is set to '$REG_BIN', which is not a file." >&2
    echo "            Refusing to render with a different CLI. Fix the path," >&2
    echo "            or unset REG_BIN to use hooks/../reg.py or PATH." >&2
    exit 1
fi

if ! REG="$(_reg_bin)"; then
    # Exit 1, for the reason the lint hook gives: the repo declares
    # .reg/config, so it has asked for the gate, and a silent skip is
    # indistinguishable from a clean run in pre-commit's output.
    echo "reg-render: no reg CLI found. Set REG_BIN=<path to reg.py>, install" >&2
    echo "            it beside this hook (hooks/../reg.py), or put 'reg' on PATH." >&2
    exit 1
fi

# --check FIRST, and the reason is the silent happy path. `reg render` prints a
# summary line unconditionally and rewrites nothing when the tree is current, so
# running it blind would put a line of output on every commit in every repo --
# and output nobody needs is what teaches people to scroll past the run where it
# mattered. --check is read-only and names every file, which is also exactly the
# list the banner has to print.
#
# -B so the gate leaves no __pycache__ in the tree it is checking.
rc=0
check_out="$(_reg render --check 2>&1)" || rc=$?

# 0: up to date, or no render_targets configured. Nothing to say.
[[ $rc -eq 0 ]] && exit 0

# Anything other than "there are findings" is a broken invocation -- an unknown
# target in .reg/config, an unreadable record, no repo. Report it verbatim and
# block; rendering on top of a CLI that just refused to read the registry is
# how a wrong tree gets written confidently. Exit 1 alone does not say which:
# reg's refusals exit 1 too, so findings are the exit 1 that lists a file.
if [[ $rc -ne 1 ]] || ! grep -q '^\(stale\|missing\|orphan\): ' <<<"$check_out"; then
    printf '\nreg-render: `reg render --check` failed (exit %s):\n\n' "$rc" >&2
    printf '%s\n\n' "$check_out" >&2
    exit 1
fi

# Findings. Regenerate, then fail with the list.
if ! render_out="$(_reg render 2>&1)"; then
    printf '\nreg-render: rules files are out of date and `reg render` failed:\n\n' >&2
    printf '%s\n\n' "$render_out" >&2
    exit 1
fi

n="$(printf '%s\n' "$check_out" | grep -c '^\(stale\|missing\|orphan\): ' || true)"
printf '\nreg-render: %s rendered rules file(s) were out of date and have been\n' "$n" >&2
printf '            regenerated. Stage them and commit again:\n\n' >&2
printf '%s\n' "$check_out" | sed -n 's/^\(stale\|missing\|orphan\): /              &/p' >&2
printf '\n            %s\n' "$render_out" >&2
printf '            These are derived from the records (ADR-0274) and are\n' >&2
printf '            committed so they reach clones that never run reg.\n\n' >&2
exit 1
