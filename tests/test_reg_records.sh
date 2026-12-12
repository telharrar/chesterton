#!/usr/bin/env bash
# Description: Unit tests for the `reg` decision registry CLI (reg.py).
#
# reg.py is stdlib-only by contract -- it runs from a Claude hook, from
# pre-commit and from cron, where the interpreter is a bare `python3` -- and so
# is everything here. No pytest, no fixtures package, no network.
#
# The headline case is the one this whole tool exists for: a record that closes
# while its body still makes a claim about a file it does not cover. That shape
# once cost a full re-investigation fifteen days after the record was marked
# fixed. If `unanchored-body-path` ever stops firing, that regression is back and
# nothing else here would notice.
#
# Split in three so the parallel runner is not left waiting on one long suite:
# tests/test_reg_records_gate.sh and tests/test_reg_records_fields.sh carry on
# from here, on the setup in tests/_records_lib.sh.
set -uo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
# shellcheck source=./_records_lib.sh
source "$TEST_DIR/_records_lib.sh"

# ---------------------------------------------------------------------------
printf '\n=== the checks can fail (self-test) ===\n'
# Every lint rule plants its own failing path. A check that cannot fail is
# decoration, and that applies to ours first.
expect_pass "lint --self-test: every rule's failing path fires" \
    python3 -B "$REG_CLI" lint --self-test -q

# ---------------------------------------------------------------------------
printf '\n=== init ===\n'
REPO="$(new_repo)"
expect_pass "init writes .reg/config"        test -f "$REPO/.reg/config"
expect_pass "init creates the record dir"    test -d "$REPO/docs/registry"
expect_pass "init creates the ADR dir"       test -d "$REPO/docs/adr"
expect_fail "init refuses to clobber"        python3 -B "$REG_CLI" --root "$REPO" init
expect_pass "init --force overwrites"        python3 -B "$REG_CLI" --root "$REPO" init --force
expect_fail "no repo, no registry"           python3 -B "$REG_CLI" --root /  query --open
# Every key this release added is DISCOVERABLE in the file the reader already
# has open, commented so it restates no default. A key documented only in
# SCHEMA.md is a key nobody configures: `hook_field_cap` and `hook_min_per_file`
# shipped that way and this is the same gap, one release later.
for key in hook_max_paths render_targets langset_ext langset_comment; do
    expect_pass "the config names # $key" \
        grep -q "^# $key" "$REPO/.reg/config"
done

# `--pre-commit` is the ONLY writing init flag that is idempotent, and it has to
# be: the common case is wiring the gate into a registry that already exists, so
# a second run must neither clobber `.reg/config` nor a `.pre-commit-config.yaml`
# somebody else wrote. Both halves are asserted below.
PCI="$SANDBOX_ROOT/init-precommit"; mkdir -p "$PCI"
expect_pass "init --pre-commit succeeds on a bare tree" \
    python3 -B "$REG_CLI" --root "$PCI" init --pre-commit
expect_pass "it writes .pre-commit-config.yaml"    test -f "$PCI/.pre-commit-config.yaml"
# The file is COMMITTED, so it must work in every clone and in CI. It used to be
# a `repo: local` naming an absolute path to the hook scripts on the machine
# that ran init, which exists nowhere else. Now: the published hooks, pinned to
# the release that wrote the file, in the manifest's order, with every stage
# they declare installed by a bare `pre-commit install`.
PCF="$PCI/.pre-commit-config.yaml"
expect_pass "the config names all three hooks, render first" \
    bash -c "grep -o 'id: reg-[a-z]*' '$PCF' | tr '\n' ' ' | grep -qx 'id: reg-render id: reg-lint id: reg-scan '"
expect_pass "it carries no machine-local path" \
    bash -c "! grep -qE '$REPO_ROOT|$HOME|entry:|repo: local' '$PCF'"
REGVER="$(python3 -B "$REG_CLI" --version | awk '{print $2}')"
expect_pass "it pins the rev of the reg that wrote it (v$REGVER)" \
    grep -qx "    rev: v$REGVER" "$PCF"
expect_pass "every hook id it names is offered by .pre-commit-hooks.yaml" \
    bash -c "for id in \$(sed -n 's/^ *- id: //p' '$PCF'); do grep -qx -- \"- id: \$id\" '$REPO_ROOT/.pre-commit-hooks.yaml' || exit 1; done"
expect_pass "a bare pre-commit install covers all three stages" \
    grep -qx 'default_install_hook_types: \[pre-commit, pre-merge-commit, pre-push\]' "$PCF"
# A marker no default config carries: `--force` would rewrite `.reg/config`
# from the defaults and lose it, so this is what distinguishes "left alone"
# from "rewritten to something that happens to exist".
printf '# handwritten: do not lose me\n' >> "$PCI/.reg/config"
printf 'repos: []\n' > "$PCI/.pre-commit-config.yaml"
expect_pass "a second run with a config present still exits 0" \
    python3 -B "$REG_CLI" --root "$PCI" init --pre-commit
expect_pass "...and does not touch the existing file" \
    grep -q '^repos: \[\]$' "$PCI/.pre-commit-config.yaml"
expect_pass "...but prints the snippet" \
    bash -c "python3 -B '$REG_CLI' --root '$PCI' init --pre-commit | grep -q 'id: reg-lint'"
expect_pass "...and leaves .reg/config alone rather than refusing" \
    grep -q '^# handwritten: do not lose me$' "$PCI/.reg/config"
mkdir -p "$SANDBOX_ROOT/init-plain"
expect_pass "plain init points at the flag" \
    bash -c "python3 -B '$REG_CLI' --root '$SANDBOX_ROOT/init-plain' init | grep -q 'reg init --pre-commit'"
expect_pass "plain init writes no .pre-commit-config.yaml" \
    bash -c "! test -e '$SANDBOX_ROOT/init-plain/.pre-commit-config.yaml'"

# ---------------------------------------------------------------------------
printf '\n=== disposition is required and has no default ===\n'
REPO="$(new_repo)"
expect_fail "new without --disposition is refused" \
    reg "$REPO" new --kind fallback --title T --affects 'src/*.py'
expect_fail "accepted without a falsifier is refused" \
    mk "$REPO" fallback T accepted --affects 'src/*.py' --reason r
expect_fail "accepted without a reason is refused" \
    mk "$REPO" fallback T accepted --affects 'src/*.py' --reopen-when 'test -e x'
expect_pass "eliminated is the cheapest path: no extra fields" \
    mk "$REPO" fallback "Fixed by failing loudly" eliminated --affects 'src/*.py'
expect_fail "TODO done without a falsifier is refused" \
    mk "$REPO" deferred T 'done' --affects 'src/*.py'
expect_fail "an unknown disposition for the kind is refused" \
    mk "$REPO" fallback T superseded --affects 'src/*.py'
expect_pass "unreviewed is legal: honest import state" \
    mk "$REPO" assumption "Imported, nobody judged it" unreviewed --affects 'src/other.py'

# ---------------------------------------------------------------------------
printf '\n=== the counter is repo-wide, across both directories ===\n'
REPO="$(new_repo)"
mk "$REPO" fallback  "First"  eliminated --affects 'src/*.py'   >/dev/null
mk "$REPO" decision  "Second" accepted   --affects 'src/**'     >/dev/null
mk "$REPO" deferred  "Third"  open       --affects 'src/other.py' >/dev/null
expect_pass "FLBK-0001 exists"  test -f "$REPO/docs/registry/FLBK-0001-first.md"
expect_pass "ADR-0002 routed to the ADR dir" test -f "$REPO/docs/adr/ADR-0002-second.md"
expect_pass "TODO-0003 continues the same sequence" \
    test -f "$REPO/docs/registry/TODO-0003-third.md"
expect_pass "no 0002 in the registry dir (numbers are not per-kind)" \
    bash -c "! ls '$REPO/docs/registry' | grep -q -- '-0002-'"

# ---------------------------------------------------------------------------
printf '\n=== the number is the identity; the prefix is an affordance ===\n'
got="$(reg "$REPO" show 0001 | sed -n 's/^id: //p')"
expect_eq "a bare number resolves"        "FLBK-0001" "$got"
got="$(reg "$REPO" show FLBK-0001 | sed -n 's/^id: //p')"
expect_eq "the prefixed form resolves"    "FLBK-0001" "$got"
got="$(reg "$REPO" show ADR-0001 | sed -n 's/^id: //p')"
expect_eq "a stale prefix still resolves by number" "FLBK-0001" "$got"
expect_fail "an unknown number does not resolve"    reg_q "$REPO" show 4242

# ---------------------------------------------------------------------------
printf '\n=== query --file returns EVERY kind ===\n'
# Gating retrieval on kind would make a mis-filed record invisible exactly when
# it matters. Mis-filing has to stay cheap, so there is no kind filter here.
n="$(reg "$REPO" query --file "$REPO/src/loaders.py" --json | grep -c '"id"')"
expect_eq "a fallback and a decision both surface for one file" "2" "$n"
n="$(reg "$REPO" query --json --open | grep -c '"id"')"
expect_eq "--open sees only what still needs a decision" "1" "$n"
out="$(reg "$REPO" query --file "$REPO/.reg/config" --compact -q 2>&1)"
expect_eq "no match prints nothing (the hook's common case is free)" "" "$out"
expect_pass "no match still exits 0" \
    reg_q "$REPO" query --file "$REPO/.reg/config" --compact -q

# ---------------------------------------------------------------------------
printf '\n=== anchors resolve in BOTH directions ===\n'
REPO="$(new_repo)"
mk "$REPO" fallback "Anchored" eliminated --affects 'src/*.py' >/dev/null
expect_pass "a clean registry lints clean" reg_q "$REPO" lint

printf '# @reg 9999\n' >> "$REPO/src/other.py"
expect_fail "a marker naming no record is an error" reg_q "$REPO" lint
printf '%s\n' "$(grep -v '@reg 9999' "$REPO/src/other.py")" > "$REPO/src/other.py"

expect_pass "a marker naming a real record is fine" \
    bash -c "printf '# @reg 0001\n' >> '$REPO/src/other.py'; python3 -B '$REG_CLI' --root '$REPO' lint >/dev/null 2>&1"
expect_pass "a stale prefix warns but does not fail the run" \
    bash -c "printf '# @reg ADR-0001\n' >> '$REPO/src/other.py'; python3 -B '$REG_CLI' --root '$REPO' lint >/dev/null 2>&1"
expect_fail "--warnings-as-errors turns that warning into a failure" \
    reg_q "$REPO" lint --warnings-as-errors

REPO="$(new_repo)"
expect_fail "a glob matching nothing is an error" \
    bash -c "python3 -B '$REG_CLI' --root '$REPO' new --kind fallback --title G --disposition eliminated --affects 'no/such/*.zz' --allow-incomplete >/dev/null 2>&1; python3 -B '$REG_CLI' --root '$REPO' lint >/dev/null 2>&1"
REPO="$(new_repo)"
expect_fail "a symbol that does not resolve is an error" \
    bash -c "python3 -B '$REG_CLI' --root '$REPO' new --kind fallback --title S --disposition eliminated --affects 'src/*.py' --symbol 'src/loaders.py::nope' --allow-incomplete >/dev/null 2>&1; python3 -B '$REG_CLI' --root '$REPO' lint >/dev/null 2>&1"
expect_pass "a symbol that does resolve is accepted" \
    bash -c "R2=\$(mktemp -d); mkdir -p \$R2/src; printf 'def parse_panel(p):\n    return 1\n' > \$R2/src/loaders.py; python3 -B '$REG_CLI' --root \$R2 init >/dev/null 2>&1; python3 -B '$REG_CLI' --root \$R2 new --kind fallback --title S --disposition eliminated --affects 'src/*.py' --symbol 'src/loaders.py::parse_panel' >/dev/null 2>&1; python3 -B '$REG_CLI' --root \$R2 lint >/dev/null 2>&1; rc=\$?; rm -rf \$R2; exit \$rc"

# ---------------------------------------------------------------------------
printf '\n=== THE REGRESSION: a closed record may not bury an open item ===\n'
# 2026-08-06 a record closed as FIXED, with a final paragraph reading "Not fixed
# here: <other file> still defaults to the old name". 2026-08-21 that exact
# defect was re-discovered from scratch and filed as new. The schema now makes it
# inexpressible -- one file, one disposition -- and this warning catches the
# legacy shape during migration.
REPO="$(new_repo)"
mk "$REPO" deferred "Migrate the legacy notes" 'done' \
    --affects 'src/other.py' --reopen-when 'ls legacy 2>/dev/null | grep -q .' >/dev/null
REC="$REPO/docs/registry/TODO-0001-migrate-the-legacy-notes.md"
printf '\nNot fixed here: `src/loaders.py` still defaults to the old name.\n' >> "$REC"
out="$(reg "$REPO" lint 2>&1)"
expect_pass "a buried claim about an uncovered file is reported" \
    bash -c "printf '%s' \"\$1\" | grep -q unanchored-body-path" _ "$out"
expect_pass "the finding names the buried file" \
    bash -c "printf '%s' \"\$1\" | grep -q 'src/loaders.py'" _ "$out"
expect_pass "adding the anchor clears it" \
    bash -c "sed -i \"s|  - src/other.py|  - src/other.py\n  - src/loaders.py|\" '$REC'; python3 -B '$REG_CLI' --root '$REPO' lint >/dev/null 2>&1"

# ---------------------------------------------------------------------------
printf '\n=== --summary-warnings: one line per rule, errors untouched ===\n'
# The failure being prevented is arithmetic, not aesthetic. On this repository
# one heuristic rule produced 115 of 130 warnings, so an ERROR -- the only thing
# `reg lint` blocks on -- arrived as one line in a hundred and thirty, above a
# footer that says "0 error(s)" on a good day. A reader who learns to skip the
# block skips the error with it.
#
# So: warnings collapse to one line per rule, errors stay one verbose line each,
# and the exit code does not move. That last one is what keeps this a rendering
# flag: if it could change the verdict, the blocking gate would be passing it.
REPO="$(new_repo)"
for i in 1 2 3 4 5; do
    mk "$REPO" fallback "Noisy $i" eliminated --affects 'src/other.py' \
        --body 'This one names `src/loaders.py`, which it does not cover.' >/dev/null
done
printf '# @reg FLBK-9001\n' >> "$REPO/src/other.py"
printf '# @reg FLBK-9002\n' >> "$REPO/src/loaders.py"

plain="$(reg "$REPO" lint 2>&1)" || true
summary="$(reg "$REPO" lint --summary-warnings 2>&1)" || true

expect_eq "without the flag, five warnings are five lines" "5" \
    "$(printf '%s\n' "$plain" | grep -c '^warn  unanchored-body-path')"
expect_eq "with it, the rule is one line" "1" \
    "$(printf '%s\n' "$summary" | grep -c '^warn  unanchored-body-path')"
expect_pass "the line carries the count" \
    bash -c "printf '%s\n' \"\$1\" | grep -q 'unanchored-body-path *5 warning(s):'" _ "$summary"
# Three sampled paths and "and 2 more" -- the remainder is of FINDINGS, so the
# two numbers must add back up to the count on the same line.
expect_eq "it samples exactly three paths" "3" \
    "$(printf '%s\n' "$summary" | grep '^warn  unanchored-body-path' \
        | sed 's/.*warning(s)://; s/ \.\.\. and .*//' | tr ',' '\n' | grep -c 'docs/registry/')"
expect_pass "and says how many it did not print" \
    bash -c "printf '%s\n' \"\$1\" | grep -q '\.\.\. and 2 more'" _ "$summary"
# Errors are never grouped: two dangling markers, two lines, each still naming
# its own file and its own message.
expect_eq "both errors stay verbose" "2" \
    "$(printf '%s\n' "$summary" | grep -c '^error dangling-marker')"
expect_pass "an error line still names the file it is about" \
    bash -c "printf '%s\n' \"\$1\" | grep -q '^error dangling-marker *src/loaders.py'" _ "$summary"
# The footer counts findings, not printed lines.
expect_pass "the footer still counts all five warnings" \
    bash -c "printf '%s\n' \"\$1\" | grep -q '2 error(s), 5 warning(s)'" _ "$summary"

reg_q "$REPO" lint; rc_plain=$?
reg_q "$REPO" lint --summary-warnings; rc_summary=$?
expect_eq "the flag does not move the exit code" "$rc_plain" "$rc_summary"

# -q outranks it: a quiet run prints no warnings at all, summarised or not.
expect_eq "-q still drops warnings entirely" "0" \
    "$(reg "$REPO" lint --summary-warnings -q 2>&1 | grep -c '^warn ')"

# ---------------------------------------------------------------------------
printf '\n=== duplicate numbers, routing, filenames ===\n'
REPO="$(new_repo)"
mk "$REPO" fallback "One" eliminated --affects 'src/*.py' >/dev/null
cp "$REPO/docs/registry/FLBK-0001-one.md" "$REPO/docs/registry/FLBK-0001-copy.md"
expect_fail "two records sharing a number is an error" reg_q "$REPO" lint

REPO="$(new_repo)"
mk "$REPO" decision "Misfiled" accepted --affects 'src/*.py' >/dev/null
mv "$REPO/docs/adr/ADR-0001-misfiled.md" "$REPO/docs/registry/ADR-0001-misfiled.md"
expect_fail "a decision outside the ADR dir is an error" reg_q "$REPO" lint

REPO="$(new_repo)"
mk "$REPO" fallback "Renamed" eliminated --affects 'src/*.py' >/dev/null
mv "$REPO/docs/registry/FLBK-0001-renamed.md" "$REPO/docs/registry/FLBK-0009-renamed.md"
expect_fail "a filename disagreeing with the id field is an error" reg_q "$REPO" lint

# ---------------------------------------------------------------------------
printf '\n=== the frontmatter subset refuses rather than guesses ===\n'
# A parser that guesses yields a record that silently means something other than
# what it says, which is the failure class this tool exists to prevent.
frontmatter_refuses() {
    python3 - "$1" <<'PY'
import sys, os
sys.path.insert(0, os.environ["REPO_ROOT"])
from reglib import frontmatter
try:
    frontmatter.parse(sys.argv[1])
except frontmatter.FrontmatterError:
    sys.exit(0)
sys.exit(1)
PY
}
expect_pass "flow sequences refused"   frontmatter_refuses 'a: [1, 2]'
expect_pass "flow mappings refused"    frontmatter_refuses 'a: {b: c}'
expect_pass "nested mappings refused"  frontmatter_refuses 'a: b: c'
expect_pass "indentation refused"      frontmatter_refuses '  a: 1'
expect_pass "tabs refused"             frontmatter_refuses "$(printf 'a:\t1')"
expect_pass "duplicate keys refused"   frontmatter_refuses 'a: 1
a: 2'
expect_pass "block scalars refused"    frontmatter_refuses 'a: |'
expect_pass "anchors refused"          frontmatter_refuses 'a: &x 1'
expect_pass "an empty bare value refused" frontmatter_refuses 'a:
b: 1'
expect_pass "unbalanced quotes refused" frontmatter_refuses 'a: "oops'
expect_pass "an unknown escape refused" frontmatter_refuses 'a: "x\ny"'
expect_pass "a bare inline comment refused" frontmatter_refuses 'a: v # note'
# The other half of the comment rule. Real YAML reads `a: #note` as an EMPTY
# value with a trailing comment; this module read it as the string '#note', and
# two parsers silently disagreeing about a value is the whole failure class the
# subset exists to prevent. The dump side quotes it, so nothing that used to
# write becomes unwritable -- asserted in the round-trip table below.
expect_pass "a bare value STARTING with # refused" frontmatter_refuses 'a: #note'
expect_pass "a bare value that is only # refused"  frontmatter_refuses 'a: #'
expect_pass "and in a list item too"               frontmatter_refuses 'a:
  - #note'
expect_fail "a quoted # is ACCEPTED"   frontmatter_refuses 'a: "#note"'
expect_fail "a # with no space before it is ACCEPTED" frontmatter_refuses 'a: c#5'
expect_fail "a quoted colon is ACCEPTED" frontmatter_refuses 'a: "Note: this"'
expect_fail "an explicit empty string is ACCEPTED" frontmatter_refuses "a: ''"

# ---------------------------------------------------------------------------
printf '\n=== nothing is written that this parser cannot read back ===\n'
# The write side of the same rule, and the reason it is a section of its own: a
# record the renderer emits and the parser refuses does not merely look wrong,
# it VANISHES. `Store.next_number` counts the records that LOADED, so the number
# the broken file claims is handed out again on the next `reg new` -- two files
# claiming ADR-0001, which is the one thing every bare `@reg 0008` marker rests
# on not happening. `reg lint` cannot even report the collision: the broken half
# is not in the store to be compared against.
#
# `Store.write` is the sole record writer, and `reg new` is its only caller --
# so gating it gates every path a record has to disk.
REPO="$(new_repo)"

# A newline is the gate's subject in the spelling NO quote rule would catch,
# which is the whole reason the check is a round-trip and not a list of hazards.
# A title ending in a quote landed here too until `_quote_if_needed` learned to
# encode it; it is asserted as WRITTEN below, because a gate that refuses a
# value the subset can carry costs more than the defect it prevents.
expect_fail "a title containing a newline is refused, not written" \
    reg_q "$REPO" new --kind decision --disposition accepted \
        --title 'multi
line' --affects 'src/*.py'

# One invocation, one status, one message -- never a pipe into grep, which would
# take the status from grep and report a refusal that did not happen.
# A second, differently-named refusal: ungated these are two files, which is
# what makes the "handed out a THIRD time" assertion below able to fail.
REFUSAL="$(reg "$REPO" new --kind decision --disposition accepted \
    --title 'another
refused title' --affects 'src/*.py' 2>&1)"
expect_pass "the refusal names the field at fault" \
    grep -q "field 'title'" <<< "$REFUSAL"
expect_pass "the refusal says why" \
    grep -q "neither 'key: value' nor" <<< "$REFUSAL"

# Nothing on disk, in either record directory. A refusal that still wrote the
# file would be a rename of the bug, not a fix.
count_records() {
    local d="$1" n=0 f
    for f in "$d"/docs/adr/*.md "$d"/docs/registry/*.md; do
        [[ -e "$f" ]] || continue
        [[ "$(basename "$f")" == "README.md" ]] && continue
        n=$((n + 1))
    done
    printf '%s' "$n"
}
expect_eq "a refused write leaves no file behind" "0" "$(count_records "$REPO")"

# And consumes no number. This is the half that actually broke the invariant:
# before the gate, the refusals above wrote their files and the record below was
# still handed ADR-0001, colliding with the first.
FIRST="$(reg "$REPO" new --kind decision --disposition accepted \
    --title 'Innocent next record' --affects 'src/*.py')"
expect_eq "a refused write consumes no number" "ADR-0001" "${FIRST%% *}"
# ...and the number is not merely REUSED, which is the whole defect. Ungated,
# each refusal above still wrote a file, neither file loaded, and ADR-0001 was
# handed out a THIRD time -- so the assertion above passes on the broken tree
# too and cannot stand alone. This one counts what is actually on disk.
expect_eq "and ADR-0001 is the only record on disk" "1" "$(count_records "$REPO")"
expect_pass "and the store lints clean afterwards" reg_q "$REPO" lint

# The gate is a round-trip, NOT a quote ban. These round-trip fine and must
# keep writing, or the fix has cost more than the defect. The trailing-quote
# pair is the one that used to be REFUSED here: `_quote_if_needed` encoded a
# value that began with a quote and not one that ended with it, so `say "hi"`
# -- an ordinary title -- could not be recorded at all.
expect_pass "an interior quote still writes" \
    reg_q "$REPO" new --kind decision --disposition accepted \
        --title 'A 6" pipe fitting' --affects 'src/*.py'
expect_pass "a leading quote still writes" \
    reg_q "$REPO" new --kind decision --disposition accepted \
        --title '"Leading quote' --affects 'src/*.py'
expect_pass "a TRAILING quote writes rather than refusing" \
    reg_q "$REPO" new --kind decision --disposition accepted \
        --title 'say "hi"' --affects 'src/*.py'
expect_pass "and a value that is nothing but a quote" \
    reg_q "$REPO" new --kind decision --disposition accepted \
        --title '"' --affects 'src/*.py'
expect_pass "a colon and a hash still write" \
    reg_q "$REPO" new --kind decision --disposition accepted \
        --title "a colon: and a #hash" --affects 'src/*.py'
expect_pass "a title that STARTS with a hash writes, quoted" \
    reg_q "$REPO" new --kind decision --disposition accepted \
        --title '#4 in the series' --affects 'src/*.py'
# Clean means READ BACK: a bare `#` on disk is now a parse refusal, so the
# record would not load and lint would report it rather than pass.
expect_pass "all seven records still lint clean" reg_q "$REPO" lint
expect_pass "and the hash-leading title went to disk quoted, not bare" \
    grep -rq 'title: "#4 in the series"' "$REPO/docs/adr/"

# Which field the gate blames is arithmetic over the RENDERED lines, so it has
# to survive a list field standing between the header and the bad one. A record
# that refuses without naming a field sends the author looking at all of them.
gate_blame() {  # <title> -> the blamed field, or ACCEPTED
    python3 - "$1" <<'PYGATE'
import os
import sys
sys.path.insert(0, os.environ["REPO_ROOT"])
from reglib import frontmatter
meta = {"id": "ADR-0001", "kind": "decision",
        "affects": ["src/a.py", "src/b.py", "src/c.py"],
        "title": sys.argv[1], "created": "2026-08-31"}
try:
    frontmatter.render_checked(meta, "Body.")
except frontmatter.FrontmatterError as exc:
    text = str(exc)
    named = [k for k in meta if "field %r" % k in text]
    print(named[0] if len(named) == 1 else "UNNAMED: " + text)
else:
    print("ACCEPTED")
PYGATE
}
expect_eq "the blamed field is right past a three-item list" \
    "title" "$(gate_blame "$(printf 'ends in\na newline')")"
expect_eq "a clean title is accepted by the gate" \
    "ACCEPTED" "$(gate_blame 'a perfectly ordinary title')"
expect_eq "and a title ending in a quote is no longer the gate's business" \
    "ACCEPTED" "$(gate_blame 'ends in a quote"')"

# ---------------------------------------------------------------------------
printf '\n=== the encoder and the parser agree, value by value ===\n'
# ONE property over a table, not a list of examples: `dump_checked` accepts a
# value IF AND ONLY IF `parse(dump(v))` hands it back unchanged. The
# biconditional is what makes this a specification -- an encoder clause added
# without its parser clause fails here, and so does a parser refusal added
# without its encoder clause, which is exactly how `say "hi"` became a title
# `reg new` could not record. Every entry marked False must be refused by BOTH
# sides; a value refused by one and accepted by the other is the divergence.
roundtrip_table() {
    python3 - <<'PYRT'
import os
import sys
sys.path.insert(0, os.environ["REPO_ROOT"])
from reglib import frontmatter as fm

# (value, does the pair round-trip?). False means BOTH sides must refuse it.
TABLE = [
    # ordinary bare scalars -- nothing here may start being quoted
    ("plain",                        True),
    ("two words",                    True),
    ("0",                            True),
    ("null",                         True),
    ("true",                         True),
    ("3.14",                         True),
    ("2026-09-10",                   True),
    ("docs/registry",                True),
    ("---",                          True),
    ("back\\slash",                  True),
    # quotes, in every position
    ('"quoted"',                     True),
    ('say "hi"',                     True),   # the trailing-quote case
    ("ends'",                        True),
    ('a "b" c',                      True),
    ('"',                            True),
    ("'",                            True),
    ("''",                           True),
    ('has: a colon and ends"',       True),   # two hazards at once
    # hashes: a comment to real YAML unless it is quoted or has no space
    ("#hash",                        True),
    ("#",                            True),
    ("a # b",                        True),
    ("c#5",                          True),   # no space before it: not a comment
    ("# leading hash and: a colon",  True),
    # leading YAML syntax
    ("[bracket]",                    True),
    ("{brace}",                      True),
    ("*star",                        True),
    ("@at",                          True),
    ("%percent",                     True),
    ("|pipe",                        True),
    # whitespace and emptiness
    ("  leading space",              True),
    ("trailing space  ",             True),
    ("",                             True),
    ("Note: this",                   True),
    ("ends with colon:",             True),
    # unicode is a string like any other
    ("héllo ünicode ✓", True),
    ("日本語のタイトル", True),
    # a line break in any spelling: no quoting rule can carry these, which is
    # why the write gate is a round-trip and not a list of hazards
    ("multi\nline",                  False),
    ("tab\there",                    False),
    ("carriage\rreturn",             False),
]
# Lists go through the same encoder, one item at a time.
LISTS = [
    (['say "hi"', "#hash", "plain", ""], True),
    (["fine", "broken\nitem"],           False),
]

bad = []
if len(TABLE) < 30:
    bad.append("the table has shrunk to %d values" % len(TABLE))
for value, want in TABLE + LISTS:
    try:
        read = fm.parse(fm.dump({"k": value})) == {"k": value}
    except fm.FrontmatterError:
        read = False
    try:
        fm.dump_checked({"k": value})
        gate = True
    except fm.FrontmatterError:
        gate = False
    if read != gate:
        bad.append("%r: the write gate says %s, the parser says %s" % (value, gate, read))
    elif read != want:
        bad.append("%r: expected %s, got %s"
                   % (value, "a round trip" if want else "a refusal on both sides",
                      "a round trip" if read else "a refusal on both sides"))
for line in bad:
    print("  " + line)
sys.exit(1 if bad else 0)
PYRT
}
expect_pass "every value round-trips, or is refused by both sides" roundtrip_table

# ---------------------------------------------------------------------------
printf '\n=== the lazy split answers exactly what one full parse answers ===\n'
# `Store.load` stopped reading the whole record: it takes the header through
# `parse_file_meta` and parks the body behind `record.DeferredBody`, which
# reaches it through `read_body`. Three files now answer what one used to, so
# the property that has to hold is that the halves AGREE with `parse_file` --
# on the metadata, on the body, and on the ERROR, message and line number
# included. The failure this prevents is silent in both directions: a header
# that parses one way for the loader and another for `reg show`, or a malformed
# record whose reported line moves and sends the reader to the wrong line.
#
# ADR-0149 is why the body half matters as much as the header. `Store.write`
# renders a LOADED record back out, so a `read_body` that returned anything but
# the original bytes would rewrite prose nobody edited.
lazy_split_agrees() {
    python3 -B -c '
import sys, os, tempfile
sys.path.insert(0, sys.argv[1])
from reglib import frontmatter as fm

HEAD = b"---\nid: ADR-0009\n---\n"

# (file bytes, must the two METADATA answers agree?). False belongs to exactly
# one case and is the point of the block below it -- see BUFFER.
cases = {
    "empty file":            (b"", True),
    "no opening fence":      (b"id: X\n", True),
    "unterminated header":   (b"---\na: 1\nb: 2\n", True),
    "opening fence only":    (b"---\n", True),
    "well formed":           (b"---\nid: ADR-0001\nkind: decision\n---\nThe body.\n", True),
    "empty body":            (b"---\nid: ADR-0002\n---\n", True),
    "--- inside the body":   (b"---\nid: ADR-0003\n---\nprose\n---\nmore\n", True),
    "blank lines under it":  (b"---\nid: ADR-0004\n---\n\n\nThe body.\n", True),
    "malformed header":      (b"---\nid: [1, 2]\n---\nbody\n", True),
    # BUFFER. An undecodable byte a few hundred bytes in still raises while
    # `parse_file_meta` is reading the HEADER, because reading line by line
    # pulls whole buffers; the same byte at 20 KB does not. So the two halves
    # legitimately diverge here, and where the divergence starts is a property
    # of the TextIOWrapper chunk size rather than of this parser. Nothing about
    # a record may depend on that, which is why the deferred reader in
    # `Store.load` converts the late fault into `record.BodyUnreadable` --
    # pinned in the block after this one.
    "bad byte inside the header buffer":
        (HEAD + b"x" * 131 + b"\xff" + b"y" * 100, True),
    "bad byte past the header buffer":
        (HEAD + b"x" * 20109 + b"\xff" + b"y" * 100, False),
}

def answer(fn, path):
    try:
        return ("ok", fn(path))
    except Exception as exc:                       # message AND line number
        return (type(exc).__name__, str(exc))

bad = []
tmp = tempfile.mkdtemp()
for name, (raw, meta_agrees) in cases.items():
    path = os.path.join(tmp, "r.md")
    with open(path, "wb") as fh:
        fh.write(raw)
    whole_meta = answer(lambda p: fm.parse_file(p)[0], path)
    if meta_agrees:
        if answer(fm.parse_file_meta, path) != whole_meta:
            bad.append("%s: parse_file_meta disagrees" % name)
    else:
        # The divergence itself, asserted rather than waved at: the whole-file
        # read cannot decode, the header-only read can. A change that made
        # these agree again would mean `parse_file_meta` had gone back to
        # reading the whole file, and this line is what would notice.
        if whole_meta[0] != "UnicodeDecodeError":
            bad.append("%s: parse_file was expected to fail to decode" % name)
        if answer(fm.parse_file_meta, path)[0] != "ok":
            bad.append("%s: parse_file_meta was expected to read the header" % name)
        continue
    # The body half is asserted only where the HEADER parses, and the asymmetry
    # is deliberate rather than a hole. `parse_file` parses both and raises on a
    # bad header before it hands back a body; `read_body` splits on the fences
    # and never looks at a scalar, so it answers where `parse_file` refuses.
    # That case cannot reach a Record: `_load_one` turns a FrontmatterError into
    # a LoadError and returns, so no DeferredBody is ever created for a record
    # whose header did not parse. Asserting equality there would pin the two
    # functions to raising for the same reason, which is not the contract --
    # the contract is that the BYTES agree wherever a body is actually reachable.
    if whole_meta[0] == "ok":
        whole_body = answer(lambda p: fm.parse_file(p)[1], path)
        if answer(fm.read_body, path) != whole_body:
            bad.append("%s: read_body disagrees" % name)
for line in bad:
    print("  " + line)
sys.exit(1 if bad else 0)' "$REPO_ROOT"
}
expect_pass "parse_file_meta and read_body agree with parse_file, errors included" \
    lazy_split_agrees

# A loaded record still writes back byte for byte. The body reaches `write`
# only through the deferred reader now, so a reader that dropped a trailing
# newline or re-joined a `---` line differently would rewrite prose nobody
# touched -- and `write` refuses an existing path, so the proof has to be an
# explicit overwrite of a record the store itself loaded.
LAZY="$(new_repo)"
mk "$LAZY" decision 'Bodies are read on demand' accepted \
    --affects 'src/*.py' --body 'Two paragraphs.

The second one, with a trailing newline and a --- line below it.' >/dev/null
expect_pass "the round-trip fixture really has a record to rewrite" \
    bash -c 'ls "$1"/docs/adr/ADR-*.md >/dev/null 2>&1' _ "$LAZY"
expect_pass "a record loaded through the deferred body rewrites byte for byte" \
    python3 -B -c '
import sys, os
sys.path.insert(0, sys.argv[1])
from reglib import store
root = sys.argv[2]
st = store.Store(root).load()
rec = st.records[0]
full = os.path.join(root, rec.path)
with open(full, "rb") as fh:
    before = fh.read()
st.write(rec, overwrite=True)
with open(full, "rb") as fh:
    sys.exit(0 if fh.read() == before else 1)' "$REPO_ROOT" "$LAZY"

# ---------------------------------------------------------------------------
printf '\n=== a body that will not read is REPORTED, not raised ===\n'
# `Store.load` reads the header and defers the body, so the three faults it
# used to catch at load -- an undecodable byte, an unreadable file, a header
# that has changed underneath -- can now arrive at FIRST ACCESS instead. Before
# the deferral, `lint` printed
#
#   error parse-error  docs/adr/...: unreadable: 'utf-8' codec can't decode ...
#   0 record(s): 1 error(s), 0 warning(s)
#
# and exited 1. After it, and before this fix, the same file produced a
# UnicodeDecodeError traceback out of the blocking pre-commit gate -- but only
# when the bad byte sat past the header read buffer, so the old behaviour was
# being preserved by nothing but chunk size. Three properties are pinned: the
# fault reaches the caller as `record.BodyUnreadable` (typed, carrying the
# path), `lint` renders it as a `parse-error` ERROR and keeps linting the other
# records, and `show` refuses instead of printing a header over an empty body.
BADBODY="$(new_repo)"
mk "$BADBODY" decision 'Readable neighbour' accepted --affects 'src/*.py' \
    --body 'This one is fine and must still be linted.' >/dev/null
python3 -B -c '
import os, sys
root = sys.argv[1]
head = ("---\nid: ADR-0900\nkind: decision\ntitle: Undecodable body\n"
        "disposition: accepted\naffects:\n  - src/*.py\ncreated: 2026-01-01\n---\n")
# PAST the header read buffer, which is the case the load no longer catches.
# A byte nearer the front would still raise inside `parse_file_meta` and this
# block would then be proving the OLD path.
with open(os.path.join(root, "docs/adr/ADR-0900-undecodable.md"), "wb") as fh:
    fh.write(head.encode() + b"x" * 20109 + b"\xff" + b"y" * 100)' "$BADBODY"
expect_pass "the undecodable-body fixture loads as a record, not as a load error" \
    python3 -B -c '
import sys
sys.path.insert(0, sys.argv[1])
from reglib import store
st = store.Store(sys.argv[2]).load()
sys.exit(0 if len(st.records) == 2 and not st.errors else 1)' \
    "$REPO_ROOT" "$BADBODY"
expect_eq "reading its body raises BodyUnreadable, naming the record" \
    "BodyUnreadable docs/adr/ADR-0900-undecodable.md unreadable" \
    "$(python3 -B -c '
import sys
sys.path.insert(0, sys.argv[1])
from reglib import store, record
st = store.Store(sys.argv[2]).load()
rec = [r for r in st.records if r.id == "ADR-0900"][0]
try:
    rec.body
except record.BodyUnreadable as exc:
    print(type(exc).__name__, exc.path, exc.message.split(":")[0])
else:
    print("NO RAISE")' "$REPO_ROOT" "$BADBODY")"
BADLINT="$(python3 -B "$REG_CLI" --root "$BADBODY" lint 2>&1)"
expect_pass "lint reports it as a parse-error, with the same wording as a load error" \
    grep -q 'parse-error.*ADR-0900-undecodable.md: unreadable:' <<<"$BADLINT"
expect_fail "lint does not traceback out of the blocking gate" \
    grep -q 'Traceback' <<<"$BADLINT"
# `expect_fail` silences the command itself, so no redirection here -- one on
# this line would redirect the ASSERTION's own result line into /dev/null and
# the check would then pass invisibly, which is the failure it exists to catch.
expect_fail "lint exits non-zero rather than passing over a record it could not read" \
    python3 -B "$REG_CLI" --root "$BADBODY" lint
# The record that IS readable must still be linted. A bare `raise` aborted the
# whole run at whichever record came first, so an unreadable body took every
# finding after it with it -- silently, since the traceback says nothing about
# the checks that never ran.
expect_pass "the readable record beside it is still counted" \
    grep -q '2 record(s)' <<<"$BADLINT"
expect_pass "reg show refuses rather than printing a header over an empty body" \
    grep -q 'ADR-0900-undecodable.md: unreadable:' \
    <<<"$(python3 -B "$REG_CLI" --root "$BADBODY" show ADR-0900 2>&1)"
expect_fail "... and exits non-zero doing it" \
    python3 -B "$REG_CLI" --root "$BADBODY" show ADR-0900

# The OTHER fault the load used to catch, and the one no fixture on disk can
# hold: the file is gone by the time the body is wanted. `mv` rather than `rm`,
# so the sandbox's own trap still removes it and nothing here deletes anything.
expect_eq "a record removed between the load and the access reports the same way" \
    "BodyUnreadable docs/adr/ADR-0900-undecodable.md unreadable" \
    "$(python3 -B -c '
import os, sys
sys.path.insert(0, sys.argv[1])
from reglib import store, record
root = sys.argv[2]
st = store.Store(root).load()
rec = [r for r in st.records if r.id == "ADR-0900"][0]
full = os.path.join(root, rec.path)
os.rename(full, full + ".moved")
try:
    rec.body
except record.BodyUnreadable as exc:
    print(type(exc).__name__, exc.path, exc.message.split(":")[0])
else:
    print("NO RAISE")
finally:
    os.rename(full + ".moved", full)' "$REPO_ROOT" "$BADBODY")"

# `write` is the one caller that must NOT absorb it. Rewriting a record from a
# body nobody could read would replace prose with whatever the reader returned,
# which is the ADR-0149 round-trip failing in the one direction that destroys
# the argument instead of refusing to save it.
expect_fail "write refuses a record whose body cannot be read" \
    python3 -B -c '
import sys
sys.path.insert(0, sys.argv[1])
from reglib import store
st = store.Store(sys.argv[2]).load()
rec = [r for r in st.records if r.id == "ADR-0900"][0]
st.write(rec, overwrite=True)' "$REPO_ROOT" "$BADBODY"

# ---------------------------------------------------------------------------
printf '\n=== Class 2: advisory scan, and the line between the classes ===\n'
# The whole point of the split is that Class 2 NEVER blocks. Its false-positive
# rate is irreducible -- a 2>/dev/null on a liveness probe is correct -- so the
# first wrong block would teach a suppression that becomes reflex, after which
# the check reports zero forever and nothing notices it stopped working.
LS="$(mktemp -d "$SANDBOX_ROOT/ls.XXXXXX")"
printf '# id\tregex\tgloss\n' > "$LS/python.conf"
printf 'or-zero\t\\bor\\s+0\\b\tunknown becomes zero\n' >> "$LS/python.conf"
printf 'bare-except\texcept\\s*:\tcatches everything\n'    >> "$LS/python.conf"
printf 'malformed-no-tabs-here\n'                              >> "$LS/python.conf"
printf 'bad-regex\t[unclosed\tshould be skipped\n'           >> "$LS/python.conf"

REPO="$(new_repo)"
mkdir -p "$REPO/src"
cat > "$REPO/src/app.py" <<'PY'
def load(d):
    n = d.get("count") or 0
    try:
        return n
    except:
        return 0
PY
scan() { (cd "$REPO" && REG_LANGSETS_DIR="$LS" python3 -B "$REG_CLI" scan "$@" 2>&1); }
scan_rc() { (cd "$REPO" && REG_LANGSETS_DIR="$LS" python3 -B "$REG_CLI" scan "$@" >/dev/null 2>&1); }

out="$(scan src/app.py)"
expect_pass "scan finds a fallback-shaped site" \
    bash -c "printf '%s' \"\$1\" | grep -q 'fallback-shaped site'" _ "$out"
expect_pass "and names the rule that matched" \
    bash -c "printf '%s' \"\$1\" | grep -q 'or-zero'" _ "$out"
scan_rc src/app.py
expect_eq "scan exits 0 even with findings -- it must never block" "0" "$?"
scan_rc --strict src/app.py
expect_eq "--strict is the opt-in that does exit 1" "1" "$?"

# A malformed langset line is SKIPPED, never guessed at, and an uncompilable
# regex does not take the whole ruleset down with it -- one bad line must not
# silently disable every other rule in the file.
expect_pass "a valid rule still fires alongside a malformed one" \
    bash -c "printf '%s' \"\$1\" | grep -q 'bare-except'" _ "$out"

# `@reg` on the line is the suppression, and it is a good one: suppressing costs
# exactly as much as recording, so it cannot become the cheap default.
cat > "$REPO/src/marked.py" <<'PY'
def load(d):
    return d.get("count") or 0  # @reg 0001
PY
out="$(scan src/marked.py)"
expect_pass "a line carrying an @reg marker is not reported again" \
    bash -c "printf '%s' \"\$1\" | grep -q 'no fallback-shaped sites'" _ "$out"

# Prose ABOUT a fallback is not a fallback, and it is the commonest false
# positive there is: the code most worth commenting is exactly the code these
# rules match. This repo's own fix for `or 0.0` was reported as an `or 0.0`.
cat > "$REPO/src/commented.py" <<'PY'
def load(d):
    # We used to write `x or 0` here; that coerced unknown to a number.
    return d["count"]
PY
out="$(scan src/commented.py)"
expect_pass "a full-line comment describing a fallback is not a site" \
    bash -c "printf '%s' \"\$1\" | grep -q 'no fallback-shaped sites'" _ "$out"

# Only FULL-LINE comments. Stripping from the first '#' would need to know about
# strings -- `2>/dev/null` and `${x:-#}` both contain one -- and mangling a real
# line to silence a rare false positive is the worse trade.
cat > "$REPO/src/trailing.py" <<'PY'
def load(d):
    return d.get("count") or 0  # trailing comment
PY
out="$(scan src/trailing.py)"
expect_pass "but code with a trailing comment still reports" \
    bash -c "printf '%s' \"\$1\" | grep -q 'or-zero'" _ "$out"

# A file type with no langset is skipped, NOT scanned with a guessed ruleset:
# python heuristics over YAML would manufacture findings, and a manufactured
# finding in an advisory report is what teaches people to ignore the report.
printf 'key: value or 0\n' > "$REPO/src/conf.yaml"
out="$(scan src/conf.yaml)"
expect_pass "a file with no langset is skipped, not guessed at" \
    bash -c "printf '%s' \"\$1\" | grep -q '0 scanned file'" _ "$out"

# --- the repo-local overlay -------------------------------------------------
# Two layers, split by who the rule is true for: the shipped set claims to hold
# everywhere reg runs, `<root>/.reg/langsets/<name>.conf` holds here. The one
# that forced this was `rustup-proxy-direct`, a rule about one host's private
# cargo/bin layout sitting in the SHIPPED shell set -- where it
# can only be noise, and noise in an advisory pass is how the pass stops being
# read.
printf '# id\tregex\tgloss\n'                            > "$LS/shell.conf"
printf 'or-true\t\\|\\|\\s*true\\b\tthe shipped gloss\n' >> "$LS/shell.conf"
printf '#!/usr/bin/env bash\nrm -f /tmp/x || true\nhouse_rule_here\n' > "$REPO/src/s.sh"

out="$(scan src/s.sh)"
expect_pass "with no overlay, the shipped rule is what fires" \
    bash -c "printf '%s' \"\$1\" | grep -q 'the shipped gloss'" _ "$out"
expect_pass "and an absent overlay is not an error" \
    bash -c "! printf '%s' \"\$1\" | grep -q 'cannot read langset'" _ "$out"

mkdir -p "$REPO/.reg/langsets"
printf 'or-true\t\\|\\|\\s*true\\b\tthe overlaid gloss\n'  > "$REPO/.reg/langsets/shell.conf"
printf 'house-rule\thouse_rule_here\tours alone\n'        >> "$REPO/.reg/langsets/shell.conf"
out="$(scan src/s.sh)"
# REPLACED, not appended beside: an id in both files is one rule, or the report
# says the same line twice under two glosses and the reader trusts neither.
expect_pass "an id present in both is replaced by the overlay" \
    bash -c "printf '%s' \"\$1\" | grep -q 'the overlaid gloss'" _ "$out"
expect_pass "and the shipped gloss is gone, not printed alongside" \
    bash -c "! printf '%s' \"\$1\" | grep -q 'the shipped gloss'" _ "$out"
expect_pass "an id only in the overlay is added" \
    bash -c "printf '%s' \"\$1\" | grep -q 'house-rule'" _ "$out"

# A broken overlay line is reported the same way a broken shipped line is --
# the overlay is not a quieter place to put a rule.
printf 'no-tabs-at-all\n' >> "$REPO/.reg/langsets/shell.conf"
out="$(scan src/s.sh)"
expect_pass "a malformed overlay line is reported, not silently dropped" \
    bash -c "printf '%s' \"\$1\" | grep -q 'TAB-separated'" _ "$out"

# --- `langset:` finally decides something ------------------------------------
# It was written by `reg init` and read by nothing. It is now the ruleset for a
# file with NO extension and no recognisable shebang -- which used to be skipped
# in silence, so a repo whose executables live in `bin/` with no suffix had a
# Class 2 pass that reported clean over them forever.
LSREPO="$(new_repo)"
mkdir -p "$LSREPO/bin" "$LSREPO/.reg/langsets"
printf 'or-true\t\\|\\|\\s*true\\b\tthe shipped gloss\n' > "$LS/shell.conf"
# No shebang, no extension: the only evidence left is the config.
printf 'cleanup() { rm -f /tmp/x || true; }\n' > "$LSREPO/bin/tool"
ls_scan() { (cd "$LSREPO" && REG_LANGSETS_DIR="$LS" python3 -B "$REG_CLI" scan "$@" 2>&1); }

out="$(ls_scan bin/tool)"
expect_pass "with langset: python an extensionless shell file is not scanned as shell" \
    bash -c "! printf '%s' \"\$1\" | grep -q 'or-true'" _ "$out"

reg_q "$LSREPO" init --force --langset shell >/dev/null
out="$(ls_scan bin/tool)"
expect_pass "langset: shell makes an extensionless bin/tool scannable" \
    bash -c "printf '%s' \"\$1\" | grep -q 'or-true'" _ "$out"

# A shebang still wins: it is evidence read from the file itself, and the config
# is a statement about the files that carry none.
printf '#!/usr/bin/env python3\nn = d.get("c") or 0\n' > "$LSREPO/bin/pytool"
out="$(ls_scan bin/pytool)"
expect_pass "but a recognisable shebang still beats the configured fallback" \
    bash -c "printf '%s' \"\$1\" | grep -q 'or-zero'" _ "$out"

# NOT a default for every unknown extension: python rules over YAML would
# manufacture findings, and a manufactured finding is what teaches a reader to
# ignore the report.
printf 'key: value || true\n' > "$LSREPO/src/conf.yaml"
out="$(ls_scan src/conf.yaml)"
expect_pass "an unknown EXTENSION is still skipped, not given the fallback" \
    bash -c "printf '%s' \"\$1\" | grep -q '0 scanned file'" _ "$out"

printf '\n=== .reg is unscannable but not un-anchorable ===\n'
# Scanning and anchoring are different questions. Nothing in .reg is source a
# Class 2 heuristic should read -- but `.reg/config` and `.reg/tools` are
# CONFIGURATION, and a setting is exactly the kind of thing a decision gets made
# about. `excluded-anchor` is a blocking error, so before this the argument for
# a skip_dirs entry could only be filed somewhere that does not govern it.
CFGREPO="$(new_repo)"
# Each `mk` is asserted: a record `new` refused writes nothing, and lint over a
# store with no such record passes -- so an unchecked scaffold would make every
# assertion below pass vacuously.
expect_pass "a record CAN be scaffolded against .reg/config" \
    mk "$CFGREPO" decision "Why .scratch is skipped" accepted \
    --affects '.reg/config'
(cd "$CFGREPO" && python3 -B "$REG_CLI" lint >/dev/null 2>&1)
expect_eq "a record anchored to .reg/config lints clean" "0" "$?"
out="$(cd "$CFGREPO" && python3 -B "$REG_CLI" query --file .reg/config 2>&1)"
expect_pass "and query --file .reg/config retrieves it" \
    bash -c "printf '%s' \"\$1\" | grep -q 'Why .scratch is skipped'" _ "$out"

printf 'jq\tany\t-\t-\t-\t--help\n' > "$CFGREPO/.reg/tools"
expect_pass "and one against .reg/tools" \
    mk "$CFGREPO" decision "jq is declared here" accepted --affects '.reg/tools'
(cd "$CFGREPO" && python3 -B "$REG_CLI" lint >/dev/null 2>&1)
expect_eq ".reg/tools is anchorable too" "0" "$?"

# The exemption is exactly those two. Anything else under .reg -- and every
# other skipped directory -- is still refused, because the built-in list is
# additive only and an escape hatch per directory would make "is this path
# inspected" answerable differently in every checkout.
: > "$CFGREPO/.reg/scratch"
expect_pass "a record naming a third .reg path is scaffolded (lint judges it)" \
    mk "$CFGREPO" decision "Anchored at a third .reg path" accepted \
    --affects '.reg/scratch'
out="$(cd "$CFGREPO" && python3 -B "$REG_CLI" lint 2>&1)" && rc=0 || rc=$?
expect_eq "another path under .reg is still an excluded-anchor error" "1" "$rc"
expect_pass "and the finding names the exclusion" \
    bash -c "printf '%s' \"\$1\" | grep -q 'excluded-anchor'" _ "$out"

# Scanning is untouched: .reg stays out of every inspection path.
out="$(cd "$CFGREPO" && python3 -B "$REG_CLI" scan .reg/config 2>&1)"
expect_pass ".reg/config is still never SCANNED" \
    bash -c "printf '%s' \"\$1\" | grep -q '0 scanned file'" _ "$out"

# A PATTERN is admitted on the same terms as a literal: when it covers one of
# the two exempt files. Before this, `.reg/*` cleared excluded-anchor and then
# died as dangling-glob, because the existence listing prunes .reg and so had
# nothing for the pattern to hit -- an anchor right by one rule and impossible
# by the next. A pattern that covers neither file is still refused.
PATREPO="$(new_repo)"
printf 'jq\tany\t-\t-\t-\t--help\n' > "$PATREPO/.reg/tools"
: > "$PATREPO/.reg/scratch"
expect_pass "a pattern over .reg that covers the exempt files is scaffolded" \
    mk "$PATREPO" decision "Both settings files are governed" accepted \
    --affects '.reg/*'
expect_pass "and it lints clean -- not excluded, and not dangling either" \
    reg_q "$PATREPO" lint
out="$(cd "$PATREPO" && python3 -B "$REG_CLI" query --file .reg/tools 2>&1)"
expect_pass "and retrieval through the pattern reaches .reg/tools" \
    bash -c "printf '%s' \"\$1\" | grep -q 'Both settings files are governed'" _ "$out"
expect_pass "a pattern over .reg that covers NEITHER exempt file is scaffolded (lint judges it)" \
    mk "$PATREPO" decision "Only the scratch file" accepted --affects '.reg/scr*'
out="$(cd "$PATREPO" && python3 -B "$REG_CLI" lint 2>&1)" && rc=0 || rc=$?
expect_eq "and is still an excluded-anchor error" "1" "$rc"
expect_pass "named as such, not as dangling" \
    bash -c "printf '%s' \"\$1\" | grep -q \"excluded-anchor.*scr\"" _ "$out"

printf '\n=== scan_exclude: not code, without leaving the tree ===\n'
# `langset:` names what an extensionless, shebang-less file IS, and one answer
# cannot be right for a repo's .bashrc and its .gitkeep at once. scan_exclude
# is the narrow boundary: the advisory passes skip the file and NOTHING else
# changes -- it still exists to dangling-glob, still anchors, and is still read
# for markers. skip_dirs would take all three away (ADR-0102).
XREPO="$(new_repo)"
sed -i 's/^langset: .*/langset: shell/' "$XREPO/.reg/config"
mkdir -p "$XREPO/bin" "$XREPO/docs/help/jq/1.7" "$XREPO/vendored"
printf 'x=${y:-1}\n' > "$XREPO/bin/tool"               # the fallback's reason to exist
printf 'x=${y:-1}\n' > "$XREPO/docs/help/jq/1.7/meta"  # reg's own output: excluded by default
printf 'x=${y:-1}\n' > "$XREPO/vendored/LICENSE"       # excluded by this repo's config
# Inserted under the key rather than appended to the file: marker_exclude is
# the LAST key init writes, so an appended item would extend that list instead.
sed -i '/^scan_exclude:/a\  - "**/LICENSE"' "$XREPO/.reg/config"
out="$(cd "$XREPO" && python3 -B "$REG_CLI" scan -v 2>&1)"
expect_pass "scan_exclude: the shebang-less script the fallback exists for is scanned" \
    bash -c "printf '%s' \"\$1\" | grep -q 'bin/tool'" _ "$out"
expect_pass "scan_exclude: reg's own capture sidecar is not, by default" \
    bash -c "! printf '%s' \"\$1\" | grep -q 'docs/help/jq'" _ "$out"
expect_pass "scan_exclude: a configured glob is honoured too" \
    bash -c "! printf '%s' \"\$1\" | grep -q 'vendored/LICENSE'" _ "$out"
# pre-commit hands changed files over BY NAME, so the typed-path branch is the
# one that has to honour the list -- a whole-tree filter alone is the half-fix.
out="$(cd "$XREPO" && python3 -B "$REG_CLI" scan docs/help/jq/1.7/meta vendored/LICENSE 2>&1)"
expect_pass "scan_exclude: an excluded file named explicitly is still not read" \
    bash -c "printf '%s' \"\$1\" | grep -q '0 scanned file'" _ "$out"
expect_pass "scan_exclude: ... but the file is still anchorable" \
    mk "$XREPO" decision "The vendored licence is deliberate" accepted \
    --affects 'vendored/LICENSE'
expect_pass "scan_exclude: and lints clean -- it exists, it is only not code" \
    reg_q "$XREPO" lint
printf '# @reg 9999\n' >> "$XREPO/vendored/LICENSE"
expect_fail "scan_exclude: the marker lint still reads it (a dangling @reg blocks)" \
    reg_q "$XREPO" lint

printf '\n=== configured skip_dirs is one inspection boundary ===\n'
# Generated, installed and vendored trees can be enormous, and pre-commit passes
# filenames explicitly. The setting therefore has to prune the whole-tree walk
# AND reject explicit candidates before opening them. It also governs marker
# lint, query and hook lookup so one key never means three different boundaries.
REPO="$(new_repo)"
mkdir -p "$REPO/vendor" "$REPO/src/database" "$REPO/.venv"
printf 'value = count or 0\n# @reg 4242\n' > "$REPO/vendor/ignored.py"
printf 'value = count or 0\n'              > "$REPO/src/database/visible.py"
printf 'value = count or 0\n'              > "$REPO/.venv/default_ignored.py"
printf 'skip_dirs:\n  - vendor\n' >> "$REPO/.reg/config"

out="$(scan -v)"
expect_pass "a configured directory is absent from a whole-tree scan" \
    bash -c "! printf '%s' \"\$1\" | grep -q 'vendor/ignored.py'" _ "$out"
expect_pass "skip names are exact, not prefixes" \
    bash -c "printf '%s' \"\$1\" | grep -q 'src/database/visible.py'" _ "$out"

out="$(scan -v vendor/ignored.py src/database/visible.py .venv/default_ignored.py)"
expect_pass "explicit candidates under configured skip_dirs are rejected" \
    bash -c "! printf '%s' \"\$1\" | grep -q 'vendor/ignored.py'" _ "$out"
expect_pass "configured additions do not replace the built-in skip set" \
    bash -c "! printf '%s' \"\$1\" | grep -q 'default_ignored.py'" _ "$out"
expect_pass "an exact non-skipped candidate still scans" \
    bash -c "printf '%s' \"\$1\" | grep -q 'src/database/visible.py'" _ "$out"

mk "$REPO" assumption "Python files share one governing rule" guarded \
    --affects '**/*.py' >/dev/null
n="$(reg "$REPO" query --file "$REPO/vendor/ignored.py" --json | grep -c '"id"')"
expect_eq "query does not retrieve records for a skipped path" "0" "$n"
n="$(reg "$REPO" query --file "$REPO/src/database/visible.py" --json | grep -c '"id"')"
expect_eq "query still retrieves records for an exact non-skipped path" "1" "$n"
out="$(printf '%s' \
    '{"hook_event_name":"PostToolUse","tool_input":{"file_path":"vendor/ignored.py"}}' \
    | (cd "$REPO" && python3 -B "$REG_CLI" hook 2>/dev/null))"
expect_eq "hook lookup is silent for a skipped path" "" "$out"
expect_pass "lint ignores marker-shaped text inside a skipped directory" reg_q "$REPO" lint

mk "$REPO" decision "Vendor code is governed directly" accepted \
    --affects 'vendor/ignored.py' >/dev/null
out="$(reg "$REPO" lint 2>&1)"
expect_pass "an anchor entering skip_dirs gets a precise structural finding" \
    bash -c "printf '%s' \"\$1\" | grep -q 'excluded-anchor'" _ "$out"
expect_pass "the excluded anchor is not misreported as merely dangling" \
    bash -c "! printf '%s' \"\$1\" | grep -q \"dangling-glob.*vendor/ignored.py\"" _ "$out"

# Pin pruning itself, not only the output. A post-walk filter would make all of
# the assertions above green while still enumerating the huge tree that caused
# this feature to be needed.
expect_pass "skip_dirs prunes os.walk before descent" \
    env REG_LIB="$REPO_ROOT" python3 -B -c '
import os
import sys
sys.path.insert(0, os.environ["REG_LIB"])
from reglib import anchors

def fake_walk(root):
    dirs = ["src", "vendor"]
    yield root, dirs, []
    if "vendor" in dirs:
        raise AssertionError("vendor was filtered after traversal")

anchors.os.walk = fake_walk
list(anchors.iter_repo_files("/repo", ["vendor"], for_scan=True))
'

INVALID="$(new_repo)"
printf 'skip_dirs:\n  - data/raw\n' >> "$INVALID/.reg/config"
out="$(reg "$INVALID" scan 2>&1)"; rc=$?
expect_eq "skip_dirs refuses path-shaped entries instead of guessing" "1" "$rc"
expect_pass "the configuration error explains the exact-name contract" \
    bash -c "printf '%s' \"\$1\" | grep -q 'exact directory names'" _ "$out"

# Rarest-first ordering. One total is unreadable: on a real repo three rules
# produce 95% of hits and bury the tail, which is the only part worth reading.
cat > "$REPO/src/many.py" <<'PY'
a = x or 0
b = y or 0
c = z or 0
try:
    pass
except:
    pass
PY
out="$(scan src/many.py)"
first_rule="$(printf '%s' "$out" | sed -n 's/^ *[0-9]\+  \([a-z-]*\).*/\1/p' | head -1)"
expect_eq "the rarest rule is listed first" "bare-except" "$first_rule"

printf '\n=== the tree walk skips .git, and only .git ===\n'
# A ".git" PREFIX test also swallows .github and .gitlab, which hold real
# anchorable files. The symptom is silent and one-directional: a record anchored
# to a CI workflow reports dangling-glob as though the workflow did not exist,
# and no @reg marker under .github is ever scanned. Nothing else notices, because
# "no such path" and "path deliberately not walked" produce the same finding.
REPO="$(new_repo)"
mkdir -p "$REPO/.github/workflows" "$REPO/.git/objects" "$REPO/src"
: > "$REPO/src/a.py"
printf 'name: ci\n' > "$REPO/.github/workflows/ci.yml"
printf 'binary junk\n'  > "$REPO/.git/objects/whatever"
mk "$REPO" decision "CI runs the suite" accepted --affects '.github/workflows/*.yml' >/dev/null
expect_pass "a record can anchor to a .github path" \
    bash -c "(cd '$REPO' && python3 -B '$REG_CLI' lint 2>&1) | grep -q 'no findings'"
expect_pass "and .git itself is still not walked" \
    bash -c "(cd '$REPO' && python3 -B '$REG_CLI' lint --self-test >/dev/null 2>&1)"
out="$(cd "$REPO" && python3 -B "$REG_CLI" query --file .github/workflows/ci.yml 2>&1)"
expect_pass "and it is retrievable by that path" \
    bash -c "printf '%s' \"\$1\" | grep -q 'CI runs the suite'" _ "$out"

printf '\n=== dotfile-rooted paths are matchable ===\n'
# `lstrip("./")` takes a character SET, not a prefix, so it ate every leading
# "." and "/" -- '.github/workflows/ci.yml' became 'github/workflows/ci.yml'.
# Every dotfile-rooted path was silently unmatchable by any glob: the record
# looked fine, the file existed, and retrieval simply returned nothing.
REPO="$(new_repo)"
mkdir -p "$REPO/.github/workflows" "$REPO/.config/sub" "$REPO/src"
: > "$REPO/src/a.py"
printf 'name: ci\n' > "$REPO/.github/workflows/ci.yml"
printf 'x\n'        > "$REPO/.config/sub/settings.toml"
mk "$REPO" decision "Dotdir anchor" accepted \
    --affects '.github/workflows/*.yml' --affects '.config/**/*.toml' >/dev/null
q() { (cd "$REPO" && python3 -B "$REG_CLI" query --file "$1" 2>&1); }
expect_pass "a leading-dot directory resolves" \
    bash -c "printf '%s' \"\$1\" | grep -q 'Dotdir anchor'" _ "$(q .github/workflows/ci.yml)"
expect_pass "a nested leading-dot directory resolves" \
    bash -c "printf '%s' \"\$1\" | grep -q 'Dotdir anchor'" _ "$(q .config/sub/settings.toml)"
expect_pass "and a './'-prefixed spelling of the same path resolves too" \
    bash -c "printf '%s' \"\$1\" | grep -q 'Dotdir anchor'" _ "$(q ./.github/workflows/ci.yml)"
expect_pass "an unrelated path still does not" \
    bash -c "printf '%s' \"\$1\" | grep -q 'no records'" _ "$(q src/a.py)"

printf '\n=== unanchored-body-path only asks for anchors that can exist ===\n'
# The guard must still fire on a real repo path (that is the F-19 case), and must
# NOT fire on a path that cannot be anchored at all: an absolute path is outside
# the repo, and .git/ is deliberately never walked. Asking for an impossible
# anchor is what teaches people to stop reading warnings.
REPO="$(new_repo)"
mkdir -p "$REPO/src"; : > "$REPO/src/a.py"; : > "$REPO/src/b.py"
mk "$REPO" decision "Mentions unanchorable paths" accepted --affects 'src/a.py' \
    --body 'Uses `/dev/tty`, writes `/tmp/x`, and edits `.git/hooks/pre-commit` inside `.git/`.' >/dev/null
expect_pass "an absolute or .git path is not demanded as an anchor" \
    bash -c "(cd '$REPO' && python3 -B '$REG_CLI' lint 2>&1) | grep -q 'no findings'"
mk "$REPO" decision "Mentions a real sibling" accepted --affects 'src/a.py' \
    --body 'Also true of `src/b.py`, which this record does not cover.' >/dev/null
expect_pass "but a real repo path in the body still warns" \
    bash -c "(cd '$REPO' && python3 -B '$REG_CLI' lint 2>&1) | grep -q 'unanchored-body-path'"
# A body naming a directory the record anchors as `dir/**` is covered: the glob
# says "everything under it", and a directory anchor of its own is refused by
# dangling-glob, so the only anchor lint could ask for is the one already there.
REPO="$(new_repo)"
mkdir -p "$REPO/pkg/sub"; : > "$REPO/pkg/sub/a.py"
mk "$REPO" decision "Names the tree it anchors" accepted --affects 'pkg/**' \
    --body 'The whole of `pkg` is shipped; `pkg/sub` too.' >/dev/null
expect_pass "a bare directory name is covered by its dir/** anchor" \
    bash -c "(cd '$REPO' && python3 -B '$REG_CLI' lint 2>&1) | grep -q 'no findings'"

printf '\n=== in-progress is open, on risk kinds too ===\n'
# "Nobody looked" and "looked, decision pending" are different states, and
# collapsing them costs the next person the investigation twice. Both must be
# OPEN, or a record with a full evidence trail silently drops out of the list of
# things still needing a decision.
REPO="$(new_repo)"
mkdir -p "$REPO/src"; : > "$REPO/src/a.py"
mk "$REPO" fallback   "Investigated, undecided" in-progress --affects 'src/a.py' >/dev/null
mk "$REPO" assumption "Also undecided"          in-progress --affects 'src/a.py' >/dev/null
mk "$REPO" deferred   "A task in flight"        in-progress --affects 'src/a.py' >/dev/null
mk "$REPO" decision   "Settled"                 accepted    --affects 'src/a.py' >/dev/null
out="$(cd "$REPO" && python3 -B "$REG_CLI" query --open 2>&1)"
expect_pass "an in-progress fallback counts as open" \
    bash -c "printf '%s' \"\$1\" | grep -q 'Investigated, undecided'" _ "$out"
expect_pass "an in-progress assumption counts as open" \
    bash -c "printf '%s' \"\$1\" | grep -q 'Also undecided'" _ "$out"
expect_pass "an in-progress task still counts as open" \
    bash -c "printf '%s' \"\$1\" | grep -q 'A task in flight'" _ "$out"
expect_pass "a settled decision does not" \
    bash -c "! printf '%s' \"\$1\" | grep -q 'Settled'" _ "$out"
expect_pass "and the registry still lints clean" \
    bash -c "(cd '$REPO' && python3 -B '$REG_CLI' lint 2>&1) | grep -q 'no findings'"
# in-progress must need no extra fields -- if adopting it cost a falsifier,
# people would leave records at `unreviewed` instead, which is the lie.
#
# `grep -qv X` is 0 when ANY line lacks X, and `reg lint` always prints a
# summary line, so the pipeline this replaced was 0 whether or not
# missing-falsifier appeared -- an assertion that could not fail. Negate the
# whole grep instead, over captured output so `lint`'s own non-zero exit under
# pipefail cannot decide the result either.
lint_out="$(cd "$REPO" && python3 -B "$REG_CLI" lint 2>&1)"
expect_pass "in-progress requires no extra fields" \
    bash -c "! printf '%s' \"\$1\" | grep -q 'missing-falsifier'" _ "$lint_out"

test_summary
