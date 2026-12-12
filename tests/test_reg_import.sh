#!/usr/bin/env bash
# Description: `reg import` -- an existing docs/adr/ in the minimal, Nygard or
# MADR shape becomes a registry without renaming a single citation that did not
# collide. The adoption path for every repository that already has ADRs.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
REG="$REPO_ROOT/reg.py"
[[ -f "$REG" ]] || { printf 'missing: %s\n' "$REG"; exit 1; }
SANDBOX_ROOT="$(mktemp -d)"
cleanup() { rm -rf "${SANDBOX_ROOT:?}"; return 0; }
trap cleanup EXIT
reg() { local d="$1"; shift; python3 -B "$REG_CLI" --root "$d" "$@"; }
reg_q() { reg "$@" >/dev/null 2>&1; }

# A repository with three foreign ADRs, one per format, and no reg records yet.
new_adopter() {
    local d; d="$(mktemp -d "$SANDBOX_ROOT/adopt.XXXXXX")"
    mkdir -p "$d/docs/adr" "$d/src/net"
    printf 'def fetch():\n    return 1\n' > "$d/src/net/client.py"
    printf 'x = 1\n' > "$d/src/app.py"
    cat > "$d/docs/adr/0001-retry-with-jitter.md" <<'M'
# Retry with jitter

We retry `src/net/client.py` calls with exponential backoff plus jitter, because the upstream rate limiter punishes synchronised retries.
M
    cat > "$d/docs/adr/0002-postgres-for-the-write-model.md" <<'N'
# 2. Postgres for the write model

Date: 2025-03-04

## Status

Accepted

## Context

We need transactions across `src/app.py` and the ledger.

## Decision

Use Postgres for the write model. Reads may use anything.

## Consequences

Migrations become a deploy step.
N
    cat > "$d/docs/adr/0003-drop-the-cache.md" <<'D'
---
status: superseded by ADR-0002
date: 2025-05-06
decision-makers: team
---
# Drop the cache

## Context and Problem Statement

The cache in front of the write model hid stale reads.

## Considered Options

* keep it
* drop it

## Decision Outcome

Chosen option: drop it, because staleness cost more than latency. See [ADR-0002](0002-postgres-for-the-write-model.md).
D
    printf '%s' "$d"
}

printf '\n=== dry run: detection, mapping, and nothing written ===\n'
AD="$(new_adopter)"
reg_q "$AD" init
OUT="$(reg "$AD" import docs/adr --dry-run 2>&1)"; RC=$?
expect_eq "dry run exits 0" "0" "$RC"
expect_pass "minimal detected and kept its number" grep -q '^0001-retry-with-jitter.md -> docs/adr/ADR-0001-retry-with-jitter.md  ADR-0001  accepted  minimal  anchors: src/net/client.py$' <<<"$OUT"
expect_pass "nygard detected with its date and disposition" grep -q '^0002-postgres-for-the-write-model.md -> docs/adr/ADR-0002-postgres-for-the-write-model.md  ADR-0002  accepted  nygard  anchors: src/app.py$' <<<"$OUT"
expect_pass "madr detected, superseded, no anchors" grep -q '^0003-drop-the-cache.md -> docs/adr/ADR-0003-drop-the-cache.md  ADR-0003  superseded  madr  anchors: -$' <<<"$OUT"
expect_pass "nothing was written" bash -c '[[ ! -e "$1"/docs/adr/ADR-0001-retry-with-jitter.md && -e "$1"/docs/adr/0001-retry-with-jitter.md ]]' _ "$AD"
expect_fail "an unknown --format is a usage error" reg_q "$AD" import docs/adr --format nope --dry-run
expect_fail "a missing source directory is an error" reg_q "$AD" import docs/nowhere --dry-run

printf '\n=== write: numbers kept, files renamed in place, imported: set ===\n'
AD2="$(new_adopter)"
reg_q "$AD2" init
expect_pass "import writes" reg_q "$AD2" import docs/adr
expect_pass "the three sources were renamed in place (same directory)" \
    bash -c 'cd "$1/docs/adr" && [[ -e ADR-0001-retry-with-jitter.md && -e ADR-0002-postgres-for-the-write-model.md && -e ADR-0003-drop-the-cache.md && ! -e 0001-retry-with-jitter.md ]]' _ "$AD2"
expect_pass "ADR-0001 is a decision, accepted, anchored, imported" \
    bash -c 'f="$1/docs/adr/ADR-0001-retry-with-jitter.md"; grep -q "^kind: decision$" "$f" && grep -q "^disposition: accepted$" "$f" && grep -q "^  - src/net/client.py$" "$f" && grep -q "^imported: 20" "$f" && grep -q "^created: 20" "$f"' _ "$AD2"
expect_pass "ADR-0002 took its date from the Date: line and its reason from ## Decision" \
    bash -c 'f="$1/docs/adr/ADR-0002-postgres-for-the-write-model.md"; grep -q "^created: 2025-03-04$" "$f" && grep -q "^reason: Use Postgres for the write model\. Reads may use anything\.$" "$f"' _ "$AD2"
expect_pass "ADR-0003 is superseded by ADR-0002 and carries no invented falsifier" \
    bash -c 'f="$1/docs/adr/ADR-0003-drop-the-cache.md"; grep -q "^superseded_by: ADR-0002$" "$f" && ! grep -q "^reopen_when:" "$f"' _ "$AD2"
# The other half (TODO-0430): lint refuses a supersession written on one
# record, so an import that wrote only this one would fail its own adoption.
expect_pass "ADR-0002 lists ADR-0003 in supersedes" \
    bash -c 'grep -qx "  - ADR-0003" "$1/docs/adr/ADR-0002-postgres-for-the-write-model.md"' _ "$AD2"
expect_fail "... so lint reports no one-sided supersession" \
    grep -q supersede-asymmetric <<<"$(python3 -B "$REG_CLI" --root "$AD2" lint 2>&1)"
expect_pass "the body is kept verbatim below the frontmatter" \
    bash -c 'grep -q "^## Considered Options$" "$1/docs/adr/ADR-0003-drop-the-cache.md"' _ "$AD2"
# Captured, then grepped, and the status taken from the SAME run (ADR-0144):
# `reg lint | grep -q x` under pipefail reports reg's status, not grep's, so the
# negated form can never fail and the positive one measures nothing.
LINT2="$(reg "$AD2" lint 2>&1)"; RC2=$?
expect_eq "lint exits 0: imported records warn as import-incomplete" "0" "$RC2"
expect_eq "ADR-0003 (no anchors, no falsifier) is exactly one import-incomplete warning" \
    "1" "$(grep -c "import-incomplete .*ADR-0003" <<<"$LINT2")"
QOUT="$(reg "$AD2" query --imported 2>&1)"
expect_eq "query --imported lists all three" "3" "$(grep -c "^ADR-000[123] " <<<"$QOUT")"
sed -i '/^imported: /d' "$AD2/docs/adr/ADR-0003-drop-the-cache.md"
expect_fail "removing imported: restores the errors it was hiding" reg_q "$AD2" lint
OUT2="$(reg "$AD2" import docs/adr 2>&1)"; RCI=$?
expect_eq "a second import exits 0" "0" "$RCI"
expect_pass "import a second time finds nothing to do" grep -q "0 record(s)" <<<"$OUT2"

# The replacement arrived in an EARLIER import, so it is already on disk: the
# second import has to complete its `supersedes` in place (TODO-0430).
AD2P="$(new_adopter)"
mkdir -p "$AD2P/later"; mv "$AD2P/docs/adr/0003-drop-the-cache.md" "$AD2P/later/"
reg_q "$AD2P" init
reg_q "$AD2P" import docs/adr
reg_q "$AD2P" import later
expect_pass "a replacement imported earlier gains the back-reference in place" \
    bash -c 'grep -qx "  - ADR-0003" "$1/docs/adr/ADR-0002-postgres-for-the-write-model.md"' _ "$AD2P"
expect_fail "... and lint reports no one-sided supersession" \
    grep -q supersede-asymmetric <<<"$(python3 -B "$REG_CLI" --root "$AD2P" lint 2>&1)"

printf '\n=== write: a colliding number is reassigned and references follow ===\n'
AD3="$(new_adopter)"
mkdir -p "$AD3/legacy"; mv "$AD3"/docs/adr/*.md "$AD3/legacy/"
# Put a citation of the number that COLLIDES into the paragraph `reason:` is
# lifted from, so the assertion below can tell "rewrote the body" from "rewrote
# the record". Editing a source here rather than adding a fourth file: another
# file would take a number and shift every assertion in this block.
sed -i 's/^Use Postgres for the write model\./Use Postgres for the write model, replacing ADR-0001./' \
    "$AD3/legacy/0002-postgres-for-the-write-model.md"
reg_q "$AD3" init
python3 -B "$REG_CLI" --root "$AD3" new --kind decision --title "Already here" --disposition accepted \
    --affects src/app.py --reason r --reopen-when never >/dev/null 2>&1     # takes ADR-0001
expect_pass "import from a directory outside adr_dir copies" reg_q "$AD3" import legacy
expect_pass "0001 collided and became ADR-0004 with legacy_id" \
    bash -c 'f="$1/docs/adr/ADR-0004-retry-with-jitter.md"; grep -q "^legacy_id: ADR-0001$" "$f"' _ "$AD3"
expect_pass "0002 and 0003 kept their numbers" \
    bash -c '[[ -e "$1/docs/adr/ADR-0002-postgres-for-the-write-model.md" && -e "$1/docs/adr/ADR-0003-drop-the-cache.md" ]]' _ "$AD3"
expect_pass "the renumbered citation reached reason:, not only the body" \
    bash -c 'f="$1/docs/adr/ADR-0002-postgres-for-the-write-model.md"; grep -q "^reason: .*replacing ADR-0004" "$f" && ! grep -q "^reason: .*ADR-0001" "$f"' _ "$AD3"
expect_pass "sources were left in place without --remove-source" bash -c '[[ -e "$1/legacy/0001-retry-with-jitter.md" ]]' _ "$AD3"
expect_pass "lint has no errors" reg_q "$AD3" lint
# The collider above is itself a decision, so `ADR-0001` still names a record
# and lint has nothing to object to. The number space is shared across kinds:
# a FALLBACK holding 0001 is the common case in a repo that adopted reg before
# importing, and there `legacy_id: ADR-0001` names nothing. It is provenance,
# not a citation, and must not be read as one -- that was a blocking error on
# the adoption commit itself.
AD3K="$(new_adopter)"
mkdir -p "$AD3K/legacy"; mv "$AD3K"/docs/adr/*.md "$AD3K/legacy/"
reg_q "$AD3K" init
python3 -B "$REG_CLI" --root "$AD3K" new --kind fallback --title "Already here" --disposition eliminated \
    --affects src/app.py >/dev/null 2>&1                                   # takes FLBK-0001
expect_pass "import beside a cross-kind collider" reg_q "$AD3K" import legacy
expect_pass "0001 collided with FLBK-0001 and kept legacy_id: ADR-0001" \
    bash -c 'grep -q "^legacy_id: ADR-0001$" "$1"/docs/adr/ADR-0004-retry-with-jitter.md' _ "$AD3K"
expect_pass "lint does not read legacy_id as a citation" reg_q "$AD3K" lint
# A replacement that is NOT in the import set. 0003 says "superseded by
# ADR-0002", but 0002's source is not being imported, and 0002 is held by an
# unrelated record already in the registry. Carrying the number across
# unchanged pointed `superseded_by` at that unrelated record, and lint passed
# it because the id resolves. The honest answer is "unknown": the field is left
# out, the run names it, and lint's missing-field error keeps it loud.
AD3S="$(new_adopter)"
mkdir -p "$AD3S/legacy"; mv "$AD3S"/docs/adr/*.md "$AD3S/legacy/"
rm "$AD3S/legacy/0002-postgres-for-the-write-model.md"
reg_q "$AD3S" init
for t in "Unrelated one" "Unrelated two"; do                               # take ADR-0001, ADR-0002
    python3 -B "$REG_CLI" --root "$AD3S" new --kind decision --title "$t" --disposition accepted \
        --affects src/app.py --reason r --reopen-when never >/dev/null 2>&1
done
OUT3S="$(reg "$AD3S" import legacy --dry-run 2>&1)"
expect_pass "dry run names the replacement outside the import set" \
    grep -q '^unresolved: 0003-drop-the-cache.md says superseded by ADR-0002, which is not in this import' <<<"$OUT3S"
OUT3S="$(reg "$AD3S" import legacy 2>&1)"
expect_pass "the write names it too" grep -q '^unresolved: 0003-drop-the-cache.md says superseded by ADR-0002' <<<"$OUT3S"
F3S="$(grep -l '^title: Drop the cache$' "$AD3S"/docs/adr/*.md)"
expect_pass "superseded, but superseded_by is not pointed at the unrelated ADR-0002" \
    bash -c 'grep -q "^disposition: superseded$" "$1" && ! grep -q "^superseded_by:" "$1"' _ "$F3S"
expect_fail "lint reports the missing replacement instead of passing it" reg_q "$AD3S" lint
# The replacement IS in the set but collided: it follows the renumbering.
AD3R="$(new_adopter)"
mkdir -p "$AD3R/legacy"; mv "$AD3R"/docs/adr/*.md "$AD3R/legacy/"
reg_q "$AD3R" init
for t in "Unrelated one" "Unrelated two"; do
    python3 -B "$REG_CLI" --root "$AD3R" new --kind decision --title "$t" --disposition accepted \
        --affects src/app.py --reason r --reopen-when never >/dev/null 2>&1
done
OUT3R="$(reg "$AD3R" import legacy 2>&1)"
F3R="$(grep -l '^title: Drop the cache$' "$AD3R"/docs/adr/*.md)"
NEW2="$(grep -l '^title: Postgres for the write model$' "$AD3R"/docs/adr/*.md | xargs -r sed -n 's/^id: //p')"
expect_pass "a collided replacement in the set follows its new number" \
    bash -c '[[ -n "$2" ]] && grep -q "^superseded_by: $2$" "$1"' _ "$F3R" "$NEW2"
expect_pass "and is not reported as unresolved" bash -c '! grep -q "^unresolved: .*superseded" <<<"$1"' _ "$OUT3R"
AD4="$(new_adopter)"
mkdir -p "$AD4/legacy"; mv "$AD4"/docs/adr/*.md "$AD4/legacy/"
reg_q "$AD4" init
expect_pass "--remove-source deletes the sources" reg_q "$AD4" import legacy --remove-source
expect_eq "legacy is empty" "0" "$(find "$AD4/legacy" -name '*.md' | wc -l)"

# --- the five rulings this task added, one block each -----------------------
# A bare repository with one ADR directory and one anchorable source file; the
# fixtures below differ only in what that ADR says, so each block reads as the
# one property it pins.
new_bare() {
    local d; d="$(mktemp -d "$SANDBOX_ROOT/bare.XXXXXX")"
    mkdir -p "$d/docs/adr" "$d/src"
    printf 'x = 1\n' > "$d/src/app.py"
    printf '%s' "$d"
}

printf '\n=== A: imported prose over budget is grandfathered, never a new error ===\n'
ADB="$(new_bare)"
LONG="$(printf 'x%.0s' {1..401})"   # 401 chars: one over the 400 default budget
cat > "$ADB/docs/adr/0001-a-long-decision.md" <<M
# A long decision

We changed src/app.py, and the argument for it is this: $LONG
M
reg_q "$ADB" init
OUTB="$(reg "$ADB" import docs/adr 2>&1)"
expect_pass "an over-budget reason imports" bash -c '[[ -e "$1/docs/adr/ADR-0001-a-long-decision.md" ]]' _ "$ADB"
expect_pass "the baseline grandfathered it" \
    bash -c 'grep -qx "ADR-0001 reason" "$1/.reg/budget-baseline"' _ "$ADB"
expect_pass "import said how many it grandfathered" \
    grep -q 'grandfathered 1 over-budget field' <<<"$OUTB"
expect_pass "lint has no errors: field-too-long-new never fires on an import" reg_q "$ADB" lint
expect_pass "the entry an earlier baseline already held is preserved" \
    bash -c 'printf "OLD-0001 reason\n" >> "$1/.reg/budget-baseline"
             rm -f "$1"/docs/adr/ADR-*.md
             cat > "$1/docs/adr/0002-another-long-one.md" <<E
# Another long one

Also about src/app.py: $2
E
             python3 -B "$3" --root "$1" import docs/adr >/dev/null 2>&1
             grep -qx "OLD-0001 reason" "$1/.reg/budget-baseline" &&
             grep -qx "ADR-0002 reason" "$1/.reg/budget-baseline"' _ "$ADB" "$LONG" "$REG"

printf '\n=== B: an NNNN-*.md link is a citation only when that file is in the set ===\n'
ADL="$(new_bare)"
cat > "$ADL/docs/adr/0002-cite-a-report.md" <<'L'
# Cite a report

We changed src/app.py. See [report](2024-report.md) and [notes](0002-not-an-adr.md).
L
reg_q "$ADL" init
expect_pass "import writes" reg_q "$ADL" import docs/adr
expect_pass "the 2024 link did not become an ADR reference" \
    bash -c 'f="$1/docs/adr/ADR-0002-cite-a-report.md"; [[ -e "$f" ]] && ! grep -q "ADR-2024" "$f"' _ "$ADL"
expect_pass "a link whose target is not a source file is left untouched" \
    bash -c 'grep -q "(0002-not-an-adr.md)" "$1/docs/adr/ADR-0002-cite-a-report.md"' _ "$ADL"
LINTL="$(reg "$ADL" lint 2>&1)"; RCL=$?
expect_eq "lint exits 0" "0" "$RCL"
expect_fail "lint reports no dangling-reference" grep -q "dangling-reference" <<<"$LINTL"

printf '\n=== C: with no adr_dir configured, records land in record_dirs[0] ===\n'
ADN="$(new_adopter)"
reg_q "$ADN" init --adr-dir ''
expect_pass "import writes" reg_q "$ADN" import docs/adr
expect_pass "the records went to docs/registry, not the repository root" \
    bash -c '[[ -e "$1/docs/registry/ADR-0001-retry-with-jitter.md" && ! -e "$1/ADR-0001-retry-with-jitter.md" ]]' _ "$ADN"
expect_pass "lint has no errors" reg_q "$ADN" lint

printf '\n=== D: a duplicated old number is unresolvable, not last-wins ===\n'
ADD="$(new_bare)"
printf '# Twin A\n\nFirst twin, about src/app.py.\n'  > "$ADD/docs/adr/0001-a.md"
printf '# Twin B\n\nSecond twin, about src/app.py.\n' > "$ADD/docs/adr/0001-b.md"
printf '# Cites the twins\n\nSee ADR-0001 for the rest, about src/app.py.\n' > "$ADD/docs/adr/0007-cites.md"
reg_q "$ADD" init
OUTD="$(reg "$ADD" import docs/adr 2>&1)"
expect_pass "both twins were renumbered and both carry legacy_id ADR-0001" \
    bash -c '[[ $(grep -lx "legacy_id: ADR-0001" "$1"/docs/adr/ADR-*.md | wc -l) -eq 2 ]]' _ "$ADD"
expect_pass "the citation became a specimen rather than pointing at one twin" \
    bash -c 'grep -q "See \`ADR-0001\` for the rest" "$1/docs/adr/ADR-0007-cites-the-twins.md"' _ "$ADD"
expect_pass "the unresolved number was named" \
    grep -qx 'unresolved: ADR-0001 is held by 2 source files; rewrite its citations by hand' <<<"$OUTD"

printf '\n=== E: a Decision Outcome that opens with bullets keeps the sentence ===\n'
ADM="$(new_bare)"
cat > "$ADM/docs/adr/0001-bulleted-outcome.md" <<'B'
---
status: accepted
date: 2025-01-02
---
# Bulleted outcome

## Context and Problem Statement

Something about src/app.py.

## Considered Options

* keep it
* drop it

## Decision Outcome

* keep it
* drop it

Chosen option: drop it, because the bullets are not the reason.
B
cat > "$ADM/docs/adr/0002-lazy-bullets.md" <<'B2'
# Lazy bullets

## Status

Accepted

## Decision

- keep it
- drop it
Drop it, about src/app.py, because a lazy continuation is not a bullet.
B2
reg_q "$ADM" init
expect_pass "import writes" reg_q "$ADM" import docs/adr
expect_pass "the MADR reason is the sentence, not the first bullet" \
    bash -c 'f="$1/docs/adr/ADR-0001-bulleted-outcome.md"; grep -q "^reason: .*because the bullets are not the reason" "$f" && ! grep -q "^reason: .\?\* keep it" "$f"' _ "$ADM"
expect_pass "bullets sharing a paragraph with the sentence are skipped too" \
    bash -c 'f="$1/docs/adr/ADR-0002-lazy-bullets.md"; grep -q "^reason: .*because a lazy continuation is not a bullet" "$f" && ! grep -q "^reason: .\?- keep it" "$f"' _ "$ADM"

printf '\n=== F: a re-run over sources left in place skips them; --force does not ===\n'
# The sources stay where they are, which is the one shape the "the source is
# gone" skip test never covered: the second run used to import all three again
# as new records with new numbers and report success.
ADF="$(new_adopter)"
mkdir -p "$ADF/legacy"; mv "$ADF"/docs/adr/*.md "$ADF/legacy/"
reg_q "$ADF" init
expect_pass "the first import writes" reg_q "$ADF" import legacy
expect_eq "three records on disk" "3" "$(find "$ADF/docs/adr" -name 'ADR-*.md' | wc -l)"
OUTF="$(reg "$ADF" import legacy 2>&1)"; RCF=$?
expect_eq "the second run exits 0" "0" "$RCF"
expect_pass "and wrote no records" grep -q '^0 record(s) written' <<<"$OUTF"
expect_eq "still three records on disk" "3" "$(find "$ADF/docs/adr" -name 'ADR-*.md' | wc -l)"
expect_eq "each source was named with the id it was already imported as" "3" \
    "$(grep -c 'skipped (already imported as ADR-000[123])' <<<"$OUTF")"
expect_pass "and the count was printed" \
    grep -qx '3 source(s) already imported; --force imports them again' <<<"$OUTF"
expect_pass "--force imports them anyway" reg_q "$ADF" import legacy --force
expect_eq "which doubles the registry, as asked" "6" "$(find "$ADF/docs/adr" -name 'ADR-*.md' | wc -l)"
# The title is what matched, so an edited H1 has to fall through to the number
# a collided source recorded as legacy_id -- ADR-0004..0006 above.
sed -i 's/^# Retry with jitter$/# Retry with jitter, reworded/' "$ADF/legacy/0001-retry-with-jitter.md"
OUTG="$(reg "$ADF" import legacy 2>&1)"
expect_pass "a retitled source is still caught by its legacy_id" \
    grep -q '^0001-retry-with-jitter.md: skipped (already imported as ADR-000[14])' <<<"$OUTG"

printf '\n=== G: a prose citation outside the set does not land on a record here (TODO-0441) ===\n'
# 0005 cites ADR-0002, whose source is not imported, while this registry's own
# ADR-0002 is an unrelated decision. Carried across unchanged, the citation
# resolved -- to the wrong record -- and lint passed it.
ADG="$(new_bare)"
mkdir -p "$ADG/legacy"
printf '# Cites the outside\n\nBuilds on ADR-0002 and ADR-0005, about src/app.py.\n' > "$ADG/legacy/0005-cites.md"
reg_q "$ADG" init
for t in "Unrelated one" "Unrelated two"; do                               # take ADR-0001, ADR-0002
    python3 -B "$REG_CLI" --root "$ADG" new --kind decision --title "$t" --disposition accepted \
        --affects src/app.py --reason r --reopen-when never >/dev/null 2>&1
done
expect_pass "the unrelated ADR-0002 exists before the import" \
    bash -c 'ls "$1"/docs/adr/ADR-0002-unrelated-two.md' _ "$ADG"
OUTG="$(reg "$ADG" import legacy --dry-run 2>&1)"
expect_pass "the dry run names the citation" \
    grep -qx 'unresolved: 0005-cites.md cites ADR-0002, which is not in this import; left as `ADR-0002` in ADR-0005 -- rewrite it by hand' <<<"$OUTG"
OUTG="$(reg "$ADG" import legacy 2>&1)"
FG="$ADG/docs/adr/ADR-0005-cites-the-outside.md"
expect_pass "the write names it too" grep -q '^unresolved: 0005-cites.md cites ADR-0002' <<<"$OUTG"
expect_pass "it is written as a specimen, not a citation of the unrelated ADR-0002" \
    grep -q 'Builds on `ADR-0002` and ADR-0005' "$FG"
expect_pass "the self-citation, in the set, is still a citation" grep -q 'and ADR-0005, about' "$FG"
expect_eq "nothing here is cited by it" "[]" \
    "$(reg "$ADG" refs ADR-0002 --json | python3 -c 'import json,sys; print([r["id"] for r in json.load(sys.stdin)["cited_by"]])')"
expect_fail "the in-set citation is not reported" grep -q 'cites ADR-0005' <<<"$OUTG"
# Inside code the id is already a specimen: wrapped again, it split the span and
# came out bare, citing the unrelated ADR-0002.
ADG3="$(new_bare)"
mkdir -p "$ADG3/legacy"
printf '# Greps the log\n\nRun `grep ADR-0002 audit.log` for src/app.py.\n\n~~~\nsed s/ADR-0002/x/\n~~~\n' \
    > "$ADG3/legacy/0005-greps.md"
reg_q "$ADG3" init
for t in "Unrelated one" "Unrelated two"; do
    python3 -B "$REG_CLI" --root "$ADG3" new --kind decision --title "$t" --disposition accepted \
        --affects src/app.py --reason r --reopen-when never >/dev/null 2>&1
done
reg_q "$ADG3" import legacy
FG3="$ADG3/docs/adr/ADR-0005-greps-the-log.md"
expect_pass "an unknown id inside a code span is left as the span had it" \
    grep -qF 'Run `grep ADR-0002 audit.log` for' "$FG3"
expect_pass "...and inside a ~~~ block" grep -qxF 'sed s/ADR-0002/x/' "$FG3"
expect_eq "...so nothing here is cited by it" "[]" \
    "$(reg "$ADG3" refs ADR-0002 --json | python3 -c 'import json,sys; print([r["id"] for r in json.load(sys.stdin)["cited_by"]])')"
# An earlier import that wrote the number vouches for it: resolved, not flagged.
ADG2="$(new_bare)"
printf '# First batch\n\nAbout src/app.py.\n' > "$ADG2/docs/adr/0003-first.md"
reg_q "$ADG2" init
reg_q "$ADG2" import docs/adr --remove-source
printf '# Second batch\n\nFollows ADR-0003, about src/app.py.\n' > "$ADG2/docs/adr/0004-second.md"
OUTG2="$(reg "$ADG2" import docs/adr 2>&1)"
expect_fail "a number an earlier import wrote is not unresolved" grep -q '^unresolved:' <<<"$OUTG2"
expect_pass "and stays a citation" grep -q 'Follows ADR-0003,' "$ADG2"/docs/adr/ADR-0004-*.md

test_summary
