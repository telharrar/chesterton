#!/usr/bin/env bash
# Description: pre-commit gate for the decision registry's Class 1 (structural)
# checks. Blocking, because every rule here is zero-false-positive by
# construction: a duplicate ID, a malformed header, a record whose kind demands
# a field it lacks, a glob matching nothing, a marker naming no record. None of
# those has a legitimate alternative reading.
#
# Class 2 heuristics (fallback-shaped code) are deliberately NOT here -- see
# pre-commit-reg-scan.sh. Their false-positive rate is irreducible, and the
# first wrong block teaches a suppression that becomes reflex.
#
# SHIPPED WITH THE CLI, not a repo-private script. It sits beside the CLI in every
# copy of chesterton, and `.pre-commit-hooks.yaml` offers it to any other
# repository as `repo: <this repo>` / `id: reg-lint`.
#
# That is why nothing below reaches for a path encoding one checkout's layout:
# `<hooks dir>/../reg.py` is the same directory relationship in a clone, in an
# install and in pre-commit's cache, so it is the one that travels.
set -euo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

# Two different questions, resolved from two different places. The registry
# belongs to whichever repo is being committed, so it comes from the working
# directory -- which pre-commit sets to the repo root. The CLI is a separate
# question, answered below.
#
# No registry here is not a failure. `reg` is opt-in per project, and a checkout
# that has never run `reg init` must still be committable. Tested FIRST, so a
# repo that does not use reg never sees a word about a missing CLI.
[[ -f ".reg/config" ]] || exit 0

# $REG_BIN -> the sibling of this script's directory -> `reg` on PATH.
# Deliberately no guess at any install root: a guessed path is a
# second source of truth that is right on one machine and silently wrong on
# every other.
#
# EXPLICIT PATH BEFORE PATH, the ordering rule reg-hook.sh states. The sibling
# is `<hooks dir>/../reg.py`, the CLI this hook SHIPS WITH -- in an
# install, in a checkout of chesterton itself, and in a CONSUMING repo too: pre-commit clones
# the whole repository at the pinned `rev`, so the sibling there is the CLI of
# exactly the revision that consumer pinned. A `reg` on PATH is some other
# installation of some other vintage, which is precisely what a pinned rev is
# meant to stop mattering.
#
# The sibling is absent only when these scripts are lifted OUT of that tree --
# vendored, hand-copied, wired by absolute path. $REG_BIN and PATH are for that
# case, and the exit 1 below is for when neither answers.
#
# Measured, not assumed: with PATH first, this repository's own blocking gate
# linted with an INSTALLED reg while the commit being gated was changing the
# CLI -- it reported two errors against records the checkout's reg accepts. A
# gate that reads code other than the code being committed is the same failure
# this hook exists to prevent, one level up.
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

# AN EXPLICIT OVERRIDE THAT CANNOT BE HONOURED IS A FAULT, NOT A FALLBACK.
# `_reg_bin` tests `-f "$REG_BIN"` and falls through when it does not hold, so a
# REG_BIN naming a path that has since moved handed the gate the SIBLING CLI
# with no word said -- the commit was then gated by exactly the CLI the operator
# asked it not to use, and reported green. The fall-through is right for an
# absent variable (nobody asked for anything) and wrong for a set one, which is
# why the two cases are separated here rather than inside the resolver.
if [[ -n "${REG_BIN:-}" && ! -f "$REG_BIN" ]]; then
    echo "reg-lint: REG_BIN is set to '$REG_BIN', which is not a file." >&2
    echo "          Refusing to silently lint with a different CLI. Fix the" >&2
    echo "          path, or unset REG_BIN to use hooks/../reg.py or PATH." >&2
    exit 1
fi

if ! REG="$(_reg_bin)"; then
    # EXIT 1, and this is the difference that matters between the two hooks. A
    # blocking gate that cannot run must block: the repo declares `.reg/config`,
    # so it has asked for the gate, and skipping would mean the commit passes a
    # check nobody performed. The previous version printed "skipping" and exited
    # 0, which is indistinguishable from a clean run in pre-commit's output.
    echo "reg-lint: no reg CLI found. Set REG_BIN=<path to reg.py>, install it" >&2
    echo "          beside this hook (hooks/../reg.py), or put 'reg' on PATH." >&2
    exit 1
fi

# -B so the gate does not leave __pycache__ in the tree it is checking.
#
# --summary-warnings, and it belongs HERE rather than in a caller's config: this
# script is also the consumer-facing hook shipped by .pre-commit-hooks.yaml, so
# a repository that adopts `id: reg-lint` gets the same rendering this one does.
# Warnings are heuristic and never block, but they are printed -- on this
# repository 115 of 130 came from one rule, and an ERROR arriving in that block
# is one line in a hundred and thirty. Grouped by rule it is two lines, and the
# errors the gate actually blocks on are readable. Nothing about the exit code
# or the finding count changes; `reg lint` by hand still prints every one.
rc=0
_reg lint --summary-warnings || rc=$?
# Rendered rules files are derived from the records. `render --check` exits 0
# when no render_targets are configured, 1 when a file is stale, missing or
# orphaned -- and regenerating is deterministic, so this block has no false
# positive. The lint exit code wins when both fail.
_reg render --check || { [[ $rc -ne 0 ]] || rc=1; }
exit "$rc"
