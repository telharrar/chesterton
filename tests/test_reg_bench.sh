#!/usr/bin/env bash
# Description: Smoke test for bench/retrieval_bench.py -- it runs, and
# it emits the table.
#
# The benchmark's real input is this repository's own history, which no test can
# carry. What CAN be pinned hermetically is the machinery around the numbers:
# that a commit changing a record and a code file together becomes a label, that
# the label survives the exists-at-C^ filter, that the hook is invoked against
# the archived tree and answers, and that the table is printed. A synthetic
# three-commit repository exercises every one of those and takes under a second,
# so this needs no `# CI: SKIP` -- there is no network, no real history and no
# global git config in the path.
#
# The three commits are the minimum that yields a label: the record and the code
# file must both exist at C^, so the commit that CREATES them cannot be the one
# that is measured.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"

REG="$REPO_ROOT/reg.py"
BENCH="$REPO_ROOT/bench/retrieval_bench.py"
for f in "$REG" "$BENCH"; do
    [[ -f "$f" ]] || { printf 'missing: %s\n' "$f"; exit 1; }
done

# One parent directory, removed as a unit (ADR-0236).
SANDBOX_ROOT="$(mktemp -d)"
cleanup() {
    rm -rf "${SANDBOX_ROOT:?}"
    return 0
}
trap cleanup EXIT

FIXTURE="$SANDBOX_ROOT/history"

# Identity and hooks are passed per invocation rather than written into the
# fixture's config: the suite must not depend on a global git identity existing,
# and a developer with a core.hooksPath set globally must not have their hooks
# run inside a test fixture.
commit() {   # commit <message>
    git -C "$FIXTURE" -c core.hooksPath=/dev/null \
        -c user.name="reg bench test" -c user.email="bench@example.invalid" \
        commit -q -m "$1"
}

mkdir -p "$FIXTURE"
git -C "$FIXTURE" init -q
# Every writing `reg` command runs with an explicit --root: the fixture, never
# the checkout this suite lives in.
python3 -B "$REG_CLI" --root "$FIXTURE" init >/dev/null 2>&1

printf '#!/usr/bin/env bash\necho one\n' > "$FIXTURE/tool.sh"
python3 -B "$REG_CLI" --root "$FIXTURE" new \
    --kind decision --title "The fixture tool prints one thing" \
    --affects "tool.sh" --disposition accepted \
    --reason "so the fixture has a record anchored to the fixture's code" \
    >/dev/null 2>&1
git -C "$FIXTURE" add -A
commit "C1: registry, a record and the code it governs"

# C2 changes BOTH -- this is the commit that becomes a label, because the record
# and the code file both existed at C1.
printf '#!/usr/bin/env bash\necho two\n' > "$FIXTURE/tool.sh"
# By its id, not by "the first .md": `reg init` also writes a README.md into
# each record directory, and a README is not a record -- a commit touching one
# yields no label at all, which is how this fixture reported zero.
RECORD="$(find "$FIXTURE/docs" -name 'ADR-*.md' -print -quit)"
printf '\nA second paragraph.\n' >> "$RECORD"
git -C "$FIXTURE" add -A
commit "C2: change the tool and its record together"

printf '#!/usr/bin/env bash\necho three\n' > "$FIXTURE/tool.sh"
git -C "$FIXTURE" add -A
commit "C3: change the tool alone"

echo "== the benchmark runs against a synthetic history =="

OUT="$SANDBOX_ROOT/out.txt"
python3 -B "$BENCH" --repo "$FIXTURE" --reg "$REG" \
    --since 2000-01-01 --progress-every 0 > "$OUT" 2>"$SANDBOX_ROOT/err.txt"
STATUS=$?

expect_eq "exit 0" "0" "$STATUS"
expect_pass "the table header is printed" \
    grep -qF '| method | labels | recall@detail | recall@tail |' "$OUT"
expect_pass "the silent column is present" \
    grep -qF '| median bytes | p90 bytes | silent | errors |' "$OUT"
expect_pass "every method has a row" \
    grep -qE '^\| reg \| [0-9]+ \|' "$OUT"
expect_pass "the null baseline is a row too" \
    grep -qE '^\| none \| [0-9]+ \| 0\.0%' "$OUT"
expect_pass "the label count is reported" grep -qF 'labels from' "$OUT"

# The one substantive assertion: C2 is a label, and the hook finds the record
# that governs the file C2 edited. A benchmark that reported a table over zero
# labels would satisfy every assertion above.
LABELS="$(sed -n 's/^# retrieval benchmark: \([0-9]*\) labels.*/\1/p' "$OUT")"
expect_eq "C2 yielded exactly one label" "1" "$LABELS"
expect_pass "reg retrieved it in the detailed section" \
    grep -qE '^\| reg \| 1 \| 100\.0% \(1\)' "$OUT"

# The silent column, on the one row where it can be read. `reg hook` ends in
# `except Exception: return EXIT_OK`, so an internal failure is indistinguishable
# from "no record governs this file" by exit code alone -- both are exit 0 with
# empty stdout. The fixture's hook DID answer, so the column must be 0 here; a
# non-zero silent count on a fixture built to produce an answer would mean the
# hook failed and the benchmark scored it as a plain miss.
REG_ROW="$(grep -E '^\| reg \|' "$OUT")"
expect_eq "reg was silent on no label" "0" \
    "$(awk -F'|' '{gsub(/ /, "", $8); print $8}' <<<"$REG_ROW")"
expect_pass "the silence split is reported" \
    grep -qE '^# reg silence: 0 label\(s\) had no record .*, 0 were the hook' "$OUT"

test_summary
