#!/usr/bin/env bash
# Description: `reg tool`, continued from tests/test_reg_tools.sh: the
# advisory flags pass, discover, help_cmd, and tool add updating a declared
# tool.
#
# One suite split in three so the parallel runner is not left waiting on it;
# the setup is shared through tests/_tools_lib.sh.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
# shellcheck source=./_tools_lib.sh
source "$TEST_DIR/_tools_lib.sh"

printf '\n=== flags: the state every repo starts in ===\n'

# `reg init` writes no manifest, so the first `tool flags` anyone runs takes the
# no-tools branch. Exit status and empty stderr together rule out a traceback.
DFRESH="$(new_repo)"
expect_fail "flags: the fresh-init fixture really has no .reg/tools" \
    test -e "$DFRESH/.reg/tools"
expect_pass "flags: a repo with no declared tools exits 0, it does not crash" \
    reg_q "$DFRESH" tool flags
expect_pass "flags: ... and it says so rather than saying nothing" \
    grep -q 'no unknown flags in' <<<"$(reg "$DFRESH" tool flags 2>&1)"
expect_fail "flags: ... with nothing on stderr, so no traceback reached it" \
    wrote_stderr "$DFRESH" tool flags
expect_pass "scan: the same tool-less repo scans clean too" \
    reg_q "$DFRESH" scan

printf '\n=== flags: advisory, and it must never block ===\n'

# ASMP-0118: exits 0 with findings unless --strict.
DF="$(new_repo)"
fake_tool "$DF" faketool "faketool 2.14.3" "Usage: faketool [--input FILE] [--output FILE] [--jobs N]"
use_sandbox_path "$DF"
reg_q "$DF" tool add faketool
reg_q "$DF" tool capture faketool

cat > "$DF/src/run.sh" <<'EOF'
#!/usr/bin/env bash
faketool --input a.txt --jobs 4
faketool --inptu b.txt
EOF

OUT="$(reg "$DF" tool flags src/run.sh 2>&1)"
expect_pass "flags: reports a flag absent from the capture" \
    grep -q -- '--inptu' <<<"$OUT"
expect_fail "flags: does not report a flag present in the capture" \
    grep -q -- "'--input' not in" <<<"$OUT"
expect_pass "flags: offers a did-you-mean" \
    grep -qi 'did you mean' <<<"$OUT"

expect_pass "flags: exits 0 even with findings" \
    reg_q "$DF" tool flags src/run.sh
expect_fail "flags: --strict DOES exit 1, so the exit-0 assertion is not vacuous" \
    reg_q "$DF" tool flags --strict src/run.sh

# ASMP-0521: a substitution is skipped as a unit and does not end the command.
cat > "$DF/src/subst.sh" <<'EOF'
#!/usr/bin/env bash
faketool --input "$(date +%s)" --jbos 2
faketool --input `date +%s` --jobz 3
faketool --input $(basename "$(pwd)") --jsob 4
EOF
OUT="$(reg "$DF" tool flags src/subst.sh 2>&1)"
expect_pass "flags: a flag after a \$(...) substitution is still checked" \
    grep -q -- '--jbos' <<<"$OUT"
expect_pass "flags: ... after a backtick substitution too" \
    grep -q -- '--jobz' <<<"$OUT"
expect_pass "flags: ... and after a nested one" \
    grep -q -- '--jsob' <<<"$OUT"
expect_fail "flags: what is inside the substitution is not read as faketool's flags" \
    grep -q -- "'+%s' not in" <<<"$OUT"

# TODO-0507: a long flag is read whole, past an underscore or a capital, on the
# capture side and the invocation side alike. Read up to the underscore, the
# typo below became `--max` on both sides and passed.
DU="$(new_repo)"
fake_tool "$DU" undertool "undertool 1.0.0" \
    "Usage: undertool [--seq_data FILE] [--max_hit_count N] [--Xmx SIZE] [--input FILE]"
use_sandbox_path "$DU"
reg_q "$DU" tool add undertool
reg_q "$DU" tool capture undertool
cat > "$DU/src/under.sh" <<'EOF'
#!/usr/bin/env bash
undertool --seq_data a.txt --max_hit_count 5 --Xmx 4g
undertool --max_hit_coun 5
undertool --Xmz 4g
undertool --inptu=--phantom
undertool ----ghost
EOF
OUTU="$(reg "$DU" tool flags src/under.sh 2>&1)"
expect_pass "flags: a typo after an underscore is reported" \
    grep -q -- "'--max_hit_coun' not in" <<<"$OUTU"
expect_pass "flags: a typo in a flag that starts with a capital is reported" \
    grep -q -- "'--Xmz' not in" <<<"$OUTU"
expect_fail "flags: an underscore flag the capture lists is not reported" \
    grep -q -- "'--max_hit_count' not in" <<<"$OUTU"
expect_fail "flags: ... nor is a capitalised one" \
    grep -q -- "'--Xmx' not in" <<<"$OUTU"
# ASMP-0521: a flag never starts inside another token.
expect_fail "flags: the value after --inptu= is not read as a flag" \
    grep -q -- "'--phantom' not in" <<<"$OUTU"
expect_pass "flags: ... while the flag before the = is still read" \
    grep -q -- "'--inptu' not in" <<<"$OUTU"
expect_fail "flags: ... nor is the tail of a run of dashes" \
    grep -q -- "'--ghost' not in" <<<"$OUTU"

# ASMP-0521: a tool name is an invocation only in command position.
cat > "$DF/src/mention.sh" <<'EOF'
#!/usr/bin/env bash
echo /usr/local/bin/faketool --notaflag
cat x | faketool --alsonot
EOF
OUTM="$(reg "$DF" tool flags src/mention.sh 2>&1)"
expect_fail "flags: a tool name inside a path is not an invocation" \
    grep -q -- '--notaflag' <<<"$OUTM"
expect_pass "flags: ... while a tool after a pipe IS one" \
    grep -q -- '--alsonot' <<<"$OUTM"

# A commented-out PIPELINE: a leading `#` alone already denies command position,
# so only the `|` makes this line need the comment skip.
cat > "$DF/src/commented.sh" <<'EOF'
#!/usr/bin/env bash
# cat x | faketool --commentedflag
EOF
OUTC="$(reg "$DF" tool flags src/commented.sh 2>&1)"
expect_fail "flags: a whole-line comment is not an invocation" \
    grep -q -- '--commentedflag' <<<"$OUTC"

cat > "$DF/src/run.sh" <<'EOF'
#!/usr/bin/env bash
faketool --inptu b.txt  # @reg 0001
EOF
OUT2="$(reg "$DF" tool flags src/run.sh 2>&1)"
expect_fail "flags: an @reg marker on the line retires it" \
    grep -q -- '--inptu' <<<"$OUT2"

# ADR-0147: a tool with no capture yields no finding, and its invocations are
# still counted. Two counts, pinned apart: 4 invocations of 2 tools, 3 of them
# carrying a flag. `rarely` sorts before `uncaptured`, so the remedy proves
# the busiest-first ranking.
reg_q "$DF" tool add uncaptured
reg_q "$DF" tool add rarely
cat > "$DF/src/unc.sh" <<'EOF'
#!/usr/bin/env bash
uncaptured --whatever
uncaptured --second
uncaptured out.txt
rarely --once
EOF
expect_pass "flags: the uncaptured fixture really has no capture on disk" \
    test ! -d "$DF/docs/help/uncaptured"
OUTU="$(reg "$DF" tool flags src/unc.sh 2>&1)"
expect_fail "flags: a tool with NO capture yields no finding, not every flag" \
    grep -q -- '--whatever' <<<"$OUTU"
expect_pass "flags: ... and the invocations are COUNTED, not dropped in silence" \
    grep -q '4 invocation(s) of 2 tool(s) with nothing captured' <<<"$OUTU"
expect_pass "flags: ... alongside how many of them carry a flag at all" \
    grep -q '3 of them carrying a long flag' <<<"$OUTU"
expect_fail "flags: ... and the headline is not the flag-bearing subset" \
    grep -q '3 invocation(s) of 2 tool(s)' <<<"$OUTU"
expect_fail "flags: ... nor the subset the headline" \
    grep -q '4 of them carrying a long flag' <<<"$OUTU"
expect_pass "flags: ... naming each tool and how many lines it cost" \
    grep -q 'uncaptured (3)' <<<"$OUTU"
expect_pass "flags: ... and the remedy is a capture of the busiest of them" \
    grep -q 'reg tool capture uncaptured$' <<<"$OUTU"
expect_fail "flags: ... routed to its own channel, not folded into the gaps" \
    grep -q 'had no capture to check against' <<<"$OUTU"
expect_fail "flags: -q silences it, as it does the gap line" \
    bash -c 'out=$(python3 -B "$1" --root "$2" tool flags -q src/unc.sh 2>&1); grep -q "nothing captured" <<<"$out"' _ "$REG" "$DF"

printf '\n=== flags: the three branches, and the gap it refuses to fill ===\n'

# ASMP-0108: an uncaptured subcommand gets no claim, never the root help.
DW="$(new_repo)"
cat > "$DW/bin/subtool" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "subtool 1.9.0"; exit 0; fi
if [[ "$1" == "cache" && "$2" == "delete" ]]; then
    echo "Usage: subtool cache delete [--purge] [--older-than DAYS]"
    exit 0
fi
echo "Usage: subtool [--quiet] <command>"
EOF
chmod +x "$DW/bin/subtool"
use_sandbox_path "$DW"
reg_q "$DW" tool add subtool --sub 'cache delete'
reg_q "$DW" tool capture subtool
expect_pass "flags: the fixture really did capture a per-subcommand file" \
    test -f "$DW/docs/help/subtool/1.9.0/cache-delete.txt"

# BRANCH 1, no subcommand word: every captured file. The pair is the pin.
cat > "$DW/src/wide.sh" <<'EOF'
#!/usr/bin/env bash
subtool --purge --nonesuch
EOF
OUTW="$(reg "$DW" tool flags src/wide.sh 2>&1)"
expect_pass "flags: with no subcommand word the line is checked" \
    grep -q -- '--nonesuch' <<<"$OUTW"
expect_fail "flags: ... against every captured file, not just root.txt" \
    grep -q -- "'--purge' not in" <<<"$OUTW"

# BRANCH 2, a captured subcommand: that file plus root.txt.
cat > "$DW/src/narrow.sh" <<'EOF'
#!/usr/bin/env bash
subtool cache-delete --quiet --nope
EOF
OUTN="$(reg "$DW" tool flags src/narrow.sh 2>&1)"
expect_pass "flags: a captured subcommand still gets the line checked" \
    grep -q -- '--nope' <<<"$OUTN"
expect_fail "flags: ... and root.txt is read alongside the subcommand file" \
    grep -q -- "'--quiet' not in" <<<"$OUTN"

# BRANCH 3, an uncaptured subcommand: no claim, and the gap is named. TWO gap
# pairs, so "the remedy names the first SORTED pair" can be observed.
cat > "$DW/src/gap.sh" <<'EOF'
#!/usr/bin/env bash
subtool frobnicate --purge --nonesuch
subtool zzlast --alsomissing
EOF
OUTG="$(reg "$DW" tool flags src/gap.sh 2>&1)"
expect_fail "flags: an UNCAPTURED subcommand yields no claim about its flags" \
    grep -q -- "not in subtool help" <<<"$OUTG"
expect_pass "flags: ... and the gap is counted, not passed off as silence" \
    grep -q 'had no capture to check against' <<<"$OUTG"
expect_pass "flags: ... naming the tool and subcommand that need declaring" \
    grep -q 'subtool frobnicate' <<<"$OUTG"
expect_pass "flags: ... and both distinct pairs are listed" \
    grep -q 'subtool zzlast' <<<"$OUTG"
expect_pass "flags: ... with the command that closes it" \
    grep -q 'reg tool add subtool --sub frobnicate' <<<"$OUTG"
expect_fail "flags: ... taken from the FIRST sorted pair, not the last" \
    grep -q -- '--sub zzlast' <<<"$OUTG"
expect_fail "flags: -q silences the gap line too" \
    bash -c 'out=$(python3 -B "$1" --root "$2" tool flags -q src/gap.sh 2>&1); grep -q "no capture" <<<"$out"' _ "$REG" "$DW"

# TODO-0112: `*` declares that the root help governs every uncaptured subcommand.
reg_q "$DW" tool add subtool --sub 'cache delete' --sub '*'
OUTS="$(reg "$DW" tool flags src/gap.sh 2>&1)"
expect_pass "flags: with '*', an uncaptured subcommand is checked against root.txt" \
    grep -q -- "--nonesuch" <<<"$OUTS"
expect_fail "flags: ... so it is no longer a gap" \
    grep -q 'had no capture to check against' <<<"$OUTS"
OUTN2="$(reg "$DW" tool flags src/narrow.sh 2>&1)"
expect_fail "flags: ... while a captured subcommand still reads its own file" \
    grep -q -- "'--quiet' not in" <<<"$OUTN2"
OUTC="$(reg "$DW" tool capture subtool -f 2>&1)"; RC=$?
expect_eq "capture: '*' is not a subcommand to capture" "0" "$RC"
expect_eq "capture: ... so only root.txt and the real subcommand are written" \
    "cache-delete.txt root.txt" "$(cd "$DW/docs/help/subtool/1.9.0" && ls -- *.txt | tr '\n' ' ' | sed 's/ $//')"
reg_q "$DW" tool add subtool --sub 'cache delete'

# ASMP-0521: the subcommand is the first lower-case word of two or more
# characters past short flags, before any long flag or separator.
cat > "$DW/src/shortflag.sh" <<'EOF'
#!/usr/bin/env bash
subtool -C /some/dir frobnicate --purge --nonesuch
EOF
OUTF="$(reg "$DW" tool flags src/shortflag.sh 2>&1)"
expect_pass "flags: the scan looks past a short flag and its value" \
    grep -q 'subtool frobnicate' <<<"$OUTF"
expect_fail "flags: ... so the line is a gap, not a claim about its flags" \
    grep -q -- 'not in subtool help' <<<"$OUTF"

# `frobnicate` has no capture: with `cache-delete` both branches print the same.
cat > "$DW/src/flagvalue.sh" <<'EOF'
#!/usr/bin/env bash
subtool --quiet frobnicate --nope
EOF
OUTFV="$(reg "$DW" tool flags src/flagvalue.sh 2>&1)"
expect_pass "flags: a word after a long flag is not read as a subcommand" \
    grep -q -- '--nope' <<<"$OUTFV"
expect_fail "flags: ... so the line is checked rather than filed as a gap" \
    grep -q 'subtool frobnicate' <<<"$OUTFV"

cat > "$DW/src/pipeline.sh" <<'EOF'
#!/usr/bin/env bash
subtool "$u" | grep -c x
subtool "$u"; echo done
EOF
OUTPL="$(reg "$DW" tool flags src/pipeline.sh 2>&1)"
expect_fail "flags: a word after a pipe is not read as a subcommand" \
    grep -q 'subtool grep' <<<"$OUTPL"
expect_fail "flags: ... nor is one after a semicolon" \
    grep -q 'subtool echo' <<<"$OUTPL"

cat > "$DW/src/posarg.sh" <<'EOF'
#!/usr/bin/env bash
subtool a.txt --nonesuch
EOF
OUTP="$(reg "$DW" tool flags src/posarg.sh 2>&1)"
expect_pass "flags: a filename argument is not read as a subcommand" \
    grep -q -- '--nonesuch' <<<"$OUTP"
expect_fail "flags: ... so it is not misreported as an uncaptured subcommand" \
    grep -q 'no capture' <<<"$OUTP"

# A short flag's one-letter VALUE reaches the shape test (`find "$d" -type f`).
cat > "$DW/src/shortvalue.sh" <<'EOF'
#!/usr/bin/env bash
subtool "$dir" -type f --nonesuch
EOF
OUTSV="$(reg "$DW" tool flags src/shortvalue.sh 2>&1)"
expect_pass "flags: a one-letter flag VALUE is not read as a subcommand" \
    grep -q -- '--nonesuch' <<<"$OUTSV"
expect_fail "flags: ... so no gap is filed for a subcommand that does not exist" \
    grep -q 'had no capture to check against' <<<"$OUTSV"
expect_fail 'flags: ... and no "--sub f" remedy is printed' \
    grep -q -- '--sub f' <<<"$OUTSV"
# Read off the function: the pair says two characters is the boundary.
expect_eq "flags: the shape test refuses a one-character word" \
    "" "$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); from reglib import tools; print(tools._subcommand_of(" -type f --x"))' "$LIB")"
expect_eq "flags: ... and accepts a two-character one" \
    "fs" "$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); from reglib import tools; print(tools._subcommand_of(" -type fs --x"))' "$LIB")"

# ASMP-0108: capture_flags answers None (no basis) for a version with no
# capture directory, never set() ("read it, found no flag"). Unreachable from
# the CLI, so asserted on the function.
expect_eq "flags: a version with no capture directory is no basis at all" \
    "None" "$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); from reglib import tools; print(tools.capture_flags(sys.argv[2], "subtool", "9.9.9"))' "$LIB" "$DW")"
expect_pass "flags: ... while a captured version yields the flags it read" \
    bash -c 'python3 -B -c "
import sys
sys.path.insert(0, sys.argv[1])
from reglib import tools
got = tools.capture_flags(sys.argv[2], \"subtool\", \"1.9.0\")
sys.exit(0 if got and \"--quiet\" in got else 1)" "$0" "$1"' "$LIB" "$DW"

# A capture that names no long flag is no basis either (ADR-0147): a gap, and
# the remedy is a recapture.
DZ="$(new_repo)"
fake_tool "$DZ" shorttool "shorttool 3.0.0" "Usage: shorttool [-x] [-v] FILE"
use_sandbox_path "$DZ"
reg_q "$DZ" tool add shorttool
reg_q "$DZ" tool capture shorttool
# `test -f` too: grep on a missing file exits 2, which the negation turns green.
expect_pass "flags: the fixture capture exists and really does name no long flag" \
    bash -c 'test -f "$0" && ! grep -q -- "--" "$0"' "$DZ/docs/help/shorttool/3.0.0/root.txt"

cat > "$DZ/src/short.sh" <<'EOF'
#!/usr/bin/env bash
shorttool --whatever file.txt
EOF
OUTZ="$(reg "$DZ" tool flags src/short.sh 2>&1)"
expect_fail "flags: an EMPTY capture yields no claim about the line" \
    grep -q -- "'--whatever' not in" <<<"$OUTZ"
expect_pass "flags: ... and it is a gap, on the same reasoning, not silence" \
    grep -q 'had no capture to check against' <<<"$OUTZ"
expect_pass "flags: ... whose remedy is a recapture" \
    grep -q 'reg tool capture shorttool -f' <<<"$OUTZ"
expect_fail "flags: ... and never a --sub with nothing after it" \
    grep -q -- '--sub' <<<"$OUTZ"
expect_fail "flags: ... and the gap list names the tool without a stray space" \
    grep -qE 'checked: shorttool +,|checked: shorttool +$' <<<"$OUTZ"

printf '\n=== flags: the CLI really does compare against the newest capture ===\n'

# ADR-0471, end to end: 1.10.0 sorts lexically below 1.9.0.
DV="$(new_repo)"
fake_tool "$DV" vtool "vtool 1.9.0" "Usage: vtool [--old]"
use_sandbox_path "$DV"
reg_q "$DV" tool add vtool
reg_q "$DV" tool capture vtool

# One minor version on, and lexically BELOW the first. --brandnew is new here.
fake_tool "$DV" vtool "vtool 1.10.0" "Usage: vtool [--old] [--brandnew]"
reg_q "$DV" tool capture vtool
expect_pass "flags: the fixture really did capture both versions" \
    test -f "$DV/docs/help/vtool/1.9.0/root.txt" -a -f "$DV/docs/help/vtool/1.10.0/root.txt"

cat > "$DV/src/v.sh" <<'EOF'
#!/usr/bin/env bash
vtool --brandnew --nosuch
EOF
OUTV="$(reg "$DV" tool flags src/v.sh 2>&1)"
expect_pass "flags: the file is checked at all" \
    grep -q -- '--nosuch' <<<"$OUTV"
expect_fail "flags: a flag added in the numerically newest capture is not reported" \
    grep -q -- "'--brandnew' not in" <<<"$OUTV"

printf '\n=== flags: the skip boundary, and the capture tree itself ===\n'

# ADR-0102: a skipped directory is not inspected, even when named.
printf 'skip_dirs:\n  - vendor\n' >> "$DW/.reg/config"
mkdir -p "$DW/vendor"
cp "$DW/src/wide.sh" "$DW/vendor/wide.sh"
OUTV="$(reg "$DW" tool flags vendor/wide.sh 2>&1)"
expect_fail "flags: a file under a skip_dir is not inspected, even when named" \
    grep -q -- '--nonesuch' <<<"$OUTV"
OUTS="$(reg "$DW" tool flags src/wide.sh 2>&1)"
expect_pass "flags: ... while the same content outside it still is" \
    grep -q -- '--nonesuch' <<<"$OUTS"

mkdir -p "$DW/docs/help/subtool/1.10.0"
expect_eq "flags: newest_capture orders versions numerically, not lexically" \
    "1.10.0" "$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); from reglib import tools; print(tools.newest_capture(sys.argv[2], "subtool"))' "$LIB" "$DW")"
expect_eq "flags: captured_versions stays lexical -- it is display, not a choice" \
    "1.10.0 1.9.0" "$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); from reglib import tools; print(" ".join(tools.captured_versions(sys.argv[2], "subtool")))' "$LIB" "$DW")"

# A version that cannot be compared must not outrank one that can, but is
# still chosen when it is all there is.
mkdir -p "$DW/docs/help/subtool/2.0-rc1"
expect_eq "flags: a non-numeric version does not outrank a numeric one" \
    "1.10.0" "$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); from reglib import tools; print(tools.newest_capture(sys.argv[2], "subtool"))' "$LIB" "$DW")"
mkdir -p "$DW/docs/help/oddtool/2.0-rc1"
expect_eq "flags: ... and is still chosen when it is all there is" \
    "2.0-rc1" "$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); from reglib import tools; print(tools.newest_capture(sys.argv[2], "oddtool"))' "$LIB" "$DW")"

# The capture tree is this subsystem's own output; the example invocations in
# a captured help are not code.
DH="$(new_repo)"
fake_tool "$DH" atool "atool 1.0.0" "$(printf 'Usage: atool [--alpha]\nPipe it like:\n  btool --nosuchflag')"
fake_tool "$DH" btool "btool 1.0.0" "Usage: btool [--beta]"
use_sandbox_path "$DH"
reg_q "$DH" tool add atool btool
reg_q "$DH" tool capture atool btool
expect_pass "flags: the fixture capture really does contain an example invocation" \
    grep -q -- 'btool --nosuchflag' "$DH/docs/help/atool/1.0.0/root.txt"
OUTH="$(reg "$DH" tool flags "docs/help/atool/1.0.0/root.txt" 2>&1)"
expect_fail "flags: the capture tree is not scanned, even when named" \
    grep -q -- '--nosuchflag' <<<"$OUTH"
cp "$DH/docs/help/atool/1.0.0/root.txt" "$DH/src/example.sh"
OUTH2="$(reg "$DH" tool flags src/example.sh 2>&1)"
expect_pass "flags: ... while the same bytes outside it are" \
    grep -q -- '--nosuchflag' <<<"$OUTH2"

printf '\n=== flags: two counts that were never pinned ===\n'

# A fresh sandbox: $DW now holds flagless capture directories (1.10.0,
# 2.0-rc1) that newest_capture would pick, turning every line into a gap.
DGAP="$(new_repo)"
cat > "$DGAP/bin/subtool" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--version" ]]; then echo "subtool 1.9.0"; exit 0; fi
if [[ "$1" == "cache" && "$2" == "delete" ]]; then
    echo "Usage: subtool cache delete [--purge] [--older-than DAYS]"
    exit 0
fi
echo "Usage: subtool [--quiet] <command>"
EOF
chmod +x "$DGAP/bin/subtool"
use_sandbox_path "$DGAP"
reg_q "$DGAP" tool add subtool --sub 'cache delete'
reg_q "$DGAP" tool add nocap
reg_q "$DGAP" tool capture subtool

# A finding, a gap and an uncaptured tool in one file: -q silences both
# not-checked channels on the findings path and leaves the findings alone
# (_render_tool_findings_text, ADR-0147).
cat > "$DGAP/src/qmix.sh" <<'EOF'
#!/usr/bin/env bash
subtool --nonesuch
subtool frobnicate --alsomissing
nocap --unjudged
EOF
OUTQ="$(reg "$DGAP" tool flags src/qmix.sh 2>&1)"
expect_pass "flags: the mixed fixture really does produce a finding" \
    grep -q -- "'--nonesuch' not in" <<<"$OUTQ"
expect_pass "flags: ... and a gap alongside it" \
    grep -q 'had no capture to check against' <<<"$OUTQ"
expect_pass "flags: ... and the uncaptured channel renders on the FINDINGS path" \
    grep -q '1 invocation(s) of 1 tool(s) with nothing captured' <<<"$OUTQ"
OUTQQ="$(reg "$DGAP" tool flags -q src/qmix.sh 2>&1)"
expect_fail "flags: -q silences the gap line on the FINDINGS path too" \
    grep -q "no capture" <<<"$OUTQQ"
expect_fail "flags: -q silences the uncaptured line on the FINDINGS path too" \
    grep -q "nothing captured" <<<"$OUTQQ"
expect_pass "flags: ... and -q leaves the findings themselves alone" \
    grep -q -- "--nonesuch" <<<"$OUTQQ"

# The gap COUNT is invocations, not distinct pairs; one pair, three lines.
cat > "$DGAP/src/gapcount.sh" <<'EOF'
#!/usr/bin/env bash
subtool frobnicate --a
subtool frobnicate --b
subtool frobnicate --c
EOF
OUTGC="$(reg "$DGAP" tool flags src/gapcount.sh 2>&1)"
expect_pass "flags: the gap count counts invocations, not distinct pairs" \
    grep -q '3 invocation(s) had no capture' <<<"$OUTGC"
# grep -o, not -c: the pairs share one line, so a line count is always 1.
expect_eq "flags: ... while the pair itself is named once" \
    "1" "$(grep -o 'subtool frobnicate' <<<"$OUTGC" | wc -l | tr -d ' ')"

printf '\n=== discover: it proposes, and never asserts ===\n'

DSC="$(new_repo)"
stub_bin "$DSC" undeclaredtool vendoredtool
use_sandbox_path "$DSC"
cat > "$DSC/src/run.sh" <<'EOF'
#!/usr/bin/env bash
cat /etc/hostname
grep -q foo bar
undeclaredtool --go
EOF

OUT="$(reg "$DSC" tool discover src/run.sh 2>&1)"
expect_pass "discover: proposes an undeclared tool" \
    grep -q 'undeclaredtool' <<<"$OUT"
expect_pass "discover: filters coreutils out via the trivial set" \
    bash -c '! grep -qw "cat" <<<"$0"' "$OUT"
expect_pass "discover: filters grep out via the trivial set" \
    bash -c '! grep -qw "grep" <<<"$0"' "$OUT"
expect_pass "discover: exits 0 WITH proposals -- it is advisory" \
    reg_q "$DSC" tool discover src/run.sh
expect_pass "discover: exits 0 over the whole tree too" \
    reg_q "$DSC" tool discover

# A `{` after a quote opens an awk or sed program, not a command group.
stub_bin "$DSC" awkbodytool groupedtool
cat > "$DSC/src/awk.sh" <<'EOF'
#!/usr/bin/env bash
awk '{ awkbodytool $1 }' input.txt
{ groupedtool --go; }
EOF
OUTAWK="$(reg "$DSC" tool discover src/awk.sh 2>&1)"
expect_fail "discover: the first word of a quoted awk program is not a command" \
    grep -q 'awkbodytool' <<<"$OUTAWK"
expect_pass "discover: ... while a real { group; } still is" \
    grep -q 'groupedtool' <<<"$OUTAWK"

reg_q "$DSC" tool add undeclaredtool
OUT2="$(reg "$DSC" tool discover src/run.sh 2>&1)"
expect_pass "discover: a declared tool is no longer proposed" \
    bash -c '! grep -q "undeclaredtool" <<<"$0"' "$OUT2"
expect_pass "discover: ... and an empty result says so rather than printing nothing" \
    grep -q 'nothing undeclared' <<<"$OUT2"

# ADR-0102, on discover's path.
printf 'skip_dirs:\n  - vendor\n' >> "$DSC/.reg/config"
mkdir -p "$DSC/vendor"
cat > "$DSC/vendor/v.sh" <<'EOF'
#!/usr/bin/env bash
vendoredtool --x
EOF
OUTSK="$(reg "$DSC" tool discover vendor/v.sh 2>&1)"
expect_fail "discover: a file under a skip_dir is not scanned, even when named" \
    grep -q 'vendoredtool' <<<"$OUTSK"
OUTSKW="$(reg "$DSC" tool discover 2>&1)"
expect_fail "discover: ... nor by the no-argument walk" \
    grep -q 'vendoredtool' <<<"$OUTSKW"
cp "$DSC/vendor/v.sh" "$DSC/src/v.sh"
OUTSK2="$(reg "$DSC" tool discover src/v.sh 2>&1)"
expect_pass "discover: ... while the same content outside it is" \
    grep -q 'vendoredtool' <<<"$OUTSK2"

# ADR-0107: the default view proposes only names that resolve on this machine,
# and says how many it hid and how to see them.
DSCR="$(new_repo)"
stub_bin "$DSCR" resolvingtool
use_sandbox_path "$DSCR"
cat > "$DSCR/src/r.sh" <<'EOF'
#!/usr/bin/env bash
cat /etc/hostname
resolvingtool --a
absent_tool --b
EOF
OUTR="$(reg "$DSCR" tool discover src/r.sh 2>&1)"
expect_pass "discover: the default proposes a candidate that resolves" \
    grep -qw 'resolvingtool' <<<"$OUTR"
expect_fail "discover: ... and hides one that does not" \
    grep -qw 'absent_tool' <<<"$OUTR"
expect_pass "discover: ... saying how many it hid" \
    grep -q '1 candidate(s) resolve to no binary on this machine and are hidden' <<<"$OUTR"
expect_pass "discover: ... and naming --all as the way to see them" \
    grep -q -- 'pass --all to see them' <<<"$OUTR"

# Hidden, never dropped: --all puts them back, annotated.
OUTRA="$(reg "$DSCR" tool discover --all src/r.sh 2>&1)"
expect_pass "discover: --all puts the non-resolving candidate back" \
    grep -qw 'absent_tool' <<<"$OUTRA"
expect_pass "discover: ... still annotated as resolving to nothing" \
    grep -qE 'absent_tool +\(resolves to no binary\)' <<<"$OUTRA"
expect_fail "discover: ... while a resolving one carries no marker" \
    grep -qE 'resolvingtool +\(resolves to no binary\)' <<<"$OUTRA"
expect_fail "discover: ... and --all has nothing left to report as hidden" \
    grep -q 'are hidden' <<<"$OUTRA"
expect_pass "discover: --all exits 0 as well" \
    reg_q "$DSCR" tool discover --all src/r.sh

# The hidden note reaches the empty case too, or an all-hidden run reads clean.
cat > "$DSCR/src/onlyghosts.sh" <<'EOF'
#!/usr/bin/env bash
absent_tool --b
EOF
OUTRG="$(reg "$DSCR" tool discover src/onlyghosts.sh 2>&1)"
expect_pass "discover: an all-hidden run still says nothing was found" \
    grep -q 'nothing undeclared' <<<"$OUTRG"
expect_pass "discover: ... and still says what it hid, rather than reading clean" \
    grep -q 'are hidden' <<<"$OUTRG"

# -q suppresses only "nothing to say"; hidden candidates are something to say.
OUTRQ="$(reg "$DSCR" tool discover -q src/onlyghosts.sh 2>&1)"
expect_pass "discover: -q still reports what the default view hid" \
    grep -q 'are hidden' <<<"$OUTRQ"
expect_fail "discover: ... while still suppressing the clean line" \
    grep -q 'nothing undeclared' <<<"$OUTRQ"

cat > "$DSCR/src/quiet.sh" <<'EOF'
#!/usr/bin/env bash
cat /etc/hostname
EOF
expect_eq "discover: -q with nothing to say prints nothing at all" \
    "" "$(reg "$DSCR" tool discover -q src/quiet.sh 2>&1)"
expect_pass "discover: ... while without -q the same file still reports clean" \
    grep -q 'nothing undeclared' <<<"$(reg "$DSCR" tool discover src/quiet.sh 2>&1)"

expect_pass "discover: -q still prints the proposal list" \
    bash -c 'out=$(python3 -B "$1" --root "$2" tool discover -q src/r.sh 2>&1); grep -qw resolvingtool <<<"$out"' _ "$REG" "$DSCR"

# The hidden count's VALUE: every fixture above hides exactly one.
cat > "$DSCR/src/mixed.sh" <<'EOF'
#!/usr/bin/env bash
resolvingtool --a
ghost_one --b
ghost_two --c
ghost_three --d
EOF
OUTRM="$(reg "$DSCR" tool discover src/mixed.sh 2>&1)"
expect_pass "discover: the mixed fixture proposes the one that resolves" \
    grep -qw 'resolvingtool' <<<"$OUTRM"
expect_pass "discover: the hidden count is the number hidden, not a constant" \
    grep -q '3 candidate(s) resolve to no binary on this machine and are hidden' <<<"$OUTRM"

# ... and it survives -q on the PROPOSAL branch too.
OUTRQP="$(reg "$DSCR" tool discover -q src/mixed.sh 2>&1)"
expect_pass "discover: -q keeps the hidden count when there are proposals too" \
    grep -q '3 candidate(s) resolve to no binary on this machine and are hidden' <<<"$OUTRQP"
expect_pass "discover: ... alongside the proposals themselves" \
    grep -qw 'resolvingtool' <<<"$OUTRQP"

# ADR-0464: an unreadable trivial set is reported, and the run degrades.
mkdir -p "$DSCR/emptyset"
ERRT="$(env REG_TOOLSETS_DIR="$DSCR/emptyset" python3 -B "$REG_CLI" --root "$DSCR" tool discover src/r.sh 2>&1 >/dev/null)"
expect_pass "discover: an unreadable trivial set is reported on stderr" \
    grep -q 'trivial set unreadable' <<<"$ERRT"
expect_pass "discover: ... naming the file it could not read" \
    grep -q "$DSCR/emptyset/trivial.conf" <<<"$ERRT"
OUTT3="$(env REG_TOOLSETS_DIR="$DSCR/emptyset" python3 -B "$REG_CLI" --root "$DSCR" tool discover src/r.sh 2>/dev/null)"
expect_pass "discover: ... and the run still completes, degraded not broken" \
    grep -qw 'resolvingtool' <<<"$OUTT3"
expect_pass "discover: ... proposing the coreutils it can no longer filter" \
    grep -qw 'cat' <<<"$OUTT3"
expect_fail "discover: while a readable trivial set says nothing on stderr" \
    wrote_stderr "$DSCR" tool discover src/r.sh

# ADR-0464: `tool_ignore` ADDS to the shipped list; it never replaces it.
DSCI="$(new_repo)"
stub_bin "$DSCI" projectnoise keepme
use_sandbox_path "$DSCI"
cat > "$DSCI/src/ig.sh" <<'EOF'
#!/usr/bin/env bash
cat foo
projectnoise --x
keepme --y
EOF
printf 'tool_ignore:\n  - projectnoise\n' >> "$DSCI/.reg/config"
OUTI="$(reg "$DSCI" tool discover src/ig.sh 2>&1)"
expect_fail "discover: tool_ignore silences a name for this project" \
    grep -qw 'projectnoise' <<<"$OUTI"
expect_pass "discover: ... while the shipped trivial set still applies -- it ADDS" \
    bash -c '! grep -qw "cat" <<<"$0"' "$OUTI"
expect_pass "discover: ... and a name in neither list is still proposed" \
    grep -qw 'keepme' <<<"$OUTI"

# REG_TOOLSETS_DIR replaces the directory; the pair shows both files were read.
DSCT="$(new_repo)"
stub_bin "$DSCT" keepme
use_sandbox_path "$DSCT"
mkdir -p "$DSCT/toolsets"
printf '# only this one\nkeepme\n' > "$DSCT/toolsets/trivial.conf"
cat > "$DSCT/src/ts.sh" <<'EOF'
#!/usr/bin/env bash
cat foo
keepme --y
EOF
OUTT="$(env REG_TOOLSETS_DIR="$DSCT/toolsets" python3 -B "$REG_CLI" --root "$DSCT" tool discover src/ts.sh 2>&1)"
expect_pass "discover: REG_TOOLSETS_DIR replaces the shipped trivial set" \
    grep -qw 'cat' <<<"$OUTT"
expect_fail "discover: ... and the override's own names are honoured" \
    grep -qw 'keepme' <<<"$OUTT"
OUTT2="$(reg "$DSCT" tool discover src/ts.sh 2>&1)"
expect_fail "discover: ... while without it the shipped set filters cat again" \
    grep -qw 'cat' <<<"$OUTT2"
expect_pass "discover: ... and keepme is back to being a proposal" \
    grep -qw 'keepme' <<<"$OUTT2"

# --min-uses is a floor on USES, not on distinct names.
DSCM="$(new_repo)"
stub_bin "$DSCM" oftentool oncetool
use_sandbox_path "$DSCM"
cat > "$DSCM/src/m.sh" <<'EOF'
#!/usr/bin/env bash
oftentool --a
oftentool --b
oncetool --c
EOF
OUTM1="$(reg "$DSCM" tool discover src/m.sh 2>&1)"
expect_pass "discover: a name used once is proposed at the default threshold" \
    grep -qw 'oncetool' <<<"$OUTM1"
expect_pass "discover: the count column counts USES, not names or files" \
    grep -qE '^ +2 +oftentool' <<<"$OUTM1"
expect_eq "discover: ... and the most-used name is printed first" \
    "oftentool" "$(sed -n 's/^ *[0-9][0-9]* *\([a-z_][a-z0-9_.-]*\).*/\1/p' <<<"$OUTM1" | head -1)"
OUTM2="$(reg "$DSCM" tool discover --min-uses 2 src/m.sh 2>&1)"
expect_fail "discover: --min-uses drops a name below the floor" \
    grep -qw 'oncetool' <<<"$OUTM2"
expect_pass "discover: ... and keeps one that meets it" \
    grep -qw 'oftentool' <<<"$OUTM2"

# ASMP-0521: command position only, through the fragment `tool flags` uses.
DSCP="$(new_repo)"
stub_bin "$DSCP" somereal otherreal notacommand commentedtool markedtool helptexttool
use_sandbox_path "$DSCP"
cat > "$DSCP/src/p.sh" <<'EOF'
#!/usr/bin/env bash
echo "see /opt/notacommand/bin for details"
somereal --x | otherreal --y
# cat x | commentedtool --z
markedtool --w  # @reg 0001
EOF
OUTPD="$(reg "$DSCP" tool discover src/p.sh 2>&1)"
expect_fail "discover: a word inside a path is not a command" \
    grep -qw 'notacommand' <<<"$OUTPD"
expect_pass "discover: a word at line start is" \
    grep -qw 'somereal' <<<"$OUTPD"
expect_pass "discover: ... and so is one after a pipe" \
    grep -qw 'otherreal' <<<"$OUTPD"
# A commented-out PIPELINE, for the same reason as in `tool flags` above.
expect_fail "discover: a whole-line comment is not an invocation" \
    grep -qw 'commentedtool' <<<"$OUTPD"
expect_fail "discover: an @reg marker retires the line here too" \
    grep -qw 'markedtool' <<<"$OUTPD"

mkdir -p "$DSCP/docs/help/atool/1.0.0"
printf 'Usage: atool\nPipe it like:\n  helptexttool --x\n' > "$DSCP/docs/help/atool/1.0.0/root.txt"
OUTHD="$(reg "$DSCP" tool discover docs/help/atool/1.0.0/root.txt 2>&1)"
expect_fail "discover: the capture tree is not scanned, even when named" \
    grep -qw 'helptexttool' <<<"$OUTHD"
cp "$DSCP/docs/help/atool/1.0.0/root.txt" "$DSCP/src/example.sh"
OUTHD2="$(reg "$DSCP" tool discover src/example.sh 2>&1)"
expect_pass "discover: ... while the same bytes outside it are" \
    grep -qw 'helptexttool' <<<"$OUTHD2"

# A candidate is lower-case-initial and two characters or more. Both names are
# stubbed so they resolve, or the resolve filter would hide them anyway.
stub_bin "$DSCP" LOUDTOOL x lowertool
cat > "$DSCP/src/shape.sh" <<'EOF'
#!/usr/bin/env bash
LOUDTOOL --a
x --b
lowertool --c
EOF
OUTSH="$(reg "$DSCP" tool discover src/shape.sh 2>&1)"
expect_pass "discover: the shape fixture is read at all" \
    grep -qw 'lowertool' <<<"$OUTSH"
expect_fail "discover: an ALL-CAPS word in command position is not a candidate" \
    grep -qw 'LOUDTOOL' <<<"$OUTSH"
# Anchored to the count column: a bare `x` matches too much of the prose.
expect_fail "discover: ... nor is a single-letter one" \
    grep -qE '^ +[0-9]+ +x$' <<<"$OUTSH"

# The shipped trivial.conf's content, read deliberately (no REG_TOOLSETS_DIR).
# xargs, find and dd are NOT trivial: their wrong flags are accepted silently.
DSCV="$(new_repo)"
use_sandbox_path "$DSCV"
cat > "$DSCV/src/vocab.sh" <<'EOF'
#!/usr/bin/env bash
find . -name '*.sh'
xargs -r rm
dd if=/dev/zero of=/tmp/x
du -sh .
df -h .
nproc --all
EOF
OUTVB="$(reg "$DSCV" tool discover src/vocab.sh 2>&1)"
expect_pass "discover: xargs is a proposal, not trivial -- its wrong flags are silent" \
    grep -qw 'xargs' <<<"$OUTVB"
expect_pass "discover: ... and so is find, for the same reason" \
    grep -qw 'find' <<<"$OUTVB"
expect_pass "discover: ... and dd, whose wrong flags are silent and destructive" \
    grep -qw 'dd' <<<"$OUTVB"
expect_fail "discover: while a plain coreutil the set claims to cover is filtered" \
    grep -qw 'du' <<<"$OUTVB"
expect_fail "discover: ... and so is its neighbour" \
    grep -qw 'df' <<<"$OUTVB"
expect_fail "discover: ... as is a tool whose whole surface is two flags" \
    grep -qw 'nproc' <<<"$OUTVB"

printf '\n=== help_cmd: a tool whose default --help is abridged ===\n'

# ADR-0467: a declared help_cmd replaces the default spellings for the root help.
DHC="$(new_repo)"

# `--help` is abridged, `--help all` is whole; `cache --help` answers and
# `cache --help all` does not. "$1 $2 $3" is what tells those apart.
cat > "$DHC/bin/abridgedtool" <<'EOF'
#!/usr/bin/env bash
case "$1 $2 $3" in
  "--version  ")   echo "abridgedtool 3.2.1" ;;
  "--help all ")   echo "Usage: abridgedtool [--long-form] [--max-time S] [--retry N]" ;;
  "--help  ")      printf 'Usage: abridgedtool [--long-form]\nThis is not the full help; use --help all\n' ;;
  "cache --help ") echo "Usage: abridgedtool cache [--purge]" ;;
  *) exit 1 ;;
esac
EOF

# Its declared help_cmd prints nothing while its default --help works: the
# capture must refuse, never fall through to the default.
cat > "$DHC/bin/silenthelptool" <<'EOF'
#!/usr/bin/env bash
case "$1 $2 $3" in
  "--version  ") echo "silenthelptool 1.1.0" ;;
  "--help  ")    echo "Usage: silenthelptool [--only-this]" ;;
  *) exit 1 ;;
esac
EOF

# No help_cmd at all: the control.
fake_tool "$DHC" plaintool "plaintool 0.4.0" "Usage: plaintool [--only-flag]"

chmod +x "$DHC/bin/abridgedtool" "$DHC/bin/silenthelptool"
use_sandbox_path "$DHC"

reg_q "$DHC" tool add abridgedtool --help-cmd '--help all' --sub cache
reg_q "$DHC" tool add plaintool
expect_eq "help_cmd: tool add writes the column, tool list reads it back" \
    "--help all" "$(reg "$DHC" tool list --field help_cmd abridgedtool)"
expect_eq "help_cmd: a tool declaring none reads back EMPTY, not a placeholder" \
    "" "$(reg "$DHC" tool list --field help_cmd plaintool)"

# Column 6 is help_cmd and note is column 7; only a hand-written line pins that.
printf 'handtool\tany\t--version\t-\t-\t-h full\ta note, seventh column\n' >> "$DHC/.reg/tools"
expect_eq "help_cmd: column 6 of a hand-written line is help_cmd" \
    "-h full" "$(reg "$DHC" tool list --field help_cmd handtool)"
expect_eq "help_cmd: ... and note is still last, at column 7" \
    "a note, seventh column" "$(reg "$DHC" tool list --field note handtool)"

# ADR-0459: a pre-help_cmd manifest's note now sits in the help_cmd column and
# is REPORTED, never run as a help spelling.
DHB="$(new_repo)"
reg_q "$DHB" tool add jq
printf 'oldstyle\tunversioned\t-\t-\t-\tupstream prints no version; flags stable\n' \
    >> "$DHB/.reg/tools"
expect_pass "old-format note: REPORTED on stderr, not read as a help spelling" \
    wrote_stderr "$DHB" tool list
expect_fail "old-format note: the line does NOT become a declared tool" \
    reg_q "$DHB" tool list oldstyle
expect_pass "old-format note: the well-formed lines still parse" \
    reg_q "$DHB" tool list jq
stderr_to "$DHB/err.txt" "$DHB" tool list
expect_pass "old-format note: the message names the column that moved" \
    grep -q 'help_cmd' "$DHB/err.txt"
DHB_BEFORE="$(cat "$DHB/.reg/tools")"
expect_fail "old-format note: tool add refuses to write over it" \
    reg_q "$DHB" tool add curl
expect_eq "old-format note: ... and the manifest is byte-identical" \
    "$DHB_BEFORE" "$(cat "$DHB/.reg/tools")"

# The same rule at write time, in a CLEAN sandbox (DHB's guard would fire first).
DHN="$(new_repo)"
reg_q "$DHN" tool add jq
expect_fail "help_cmd: the CLI refuses a value that is prose, not a spelling" \
    reg_q "$DHN" tool add prosetool --help-cmd 'upstream prints no version'
expect_fail "help_cmd: ... and the refused declaration was not written" \
    grep -q 'prosetool' "$DHN/.reg/tools"

AT="$DHC/docs/help/abridgedtool/3.2.1"
expect_pass "help_cmd: capture succeeds for a tool declaring one" \
    reg_q "$DHC" tool capture abridgedtool
expect_pass "help_cmd: the capture holds the FULL help, not the abridgement" \
    grep -q -- '--max-time' "$AT/root.txt"
expect_fail "help_cmd: ... and not the abridged text the default would have got" \
    grep -q 'This is not the full help' "$AT/root.txt"
expect_pass "help_cmd: meta records the declared spelling in the argv it ran" \
    grep -q -- '/bin/abridgedtool --help all$' "$AT/meta"
expect_fail "help_cmd: ... and not a bare --help that was never run" \
    grep -q -- '/bin/abridgedtool --help$' "$AT/meta"

# Per-tool means the ROOT capture: a subcommand still appends the defaults.
expect_pass "help_cmd: a subcommand still falls through the default spellings" \
    test -f "$AT/cache.txt"
expect_pass "help_cmd: ... and the meta records THAT argv, not the declared one" \
    grep -q -- '/bin/abridgedtool cache --help$' "$AT/meta"

expect_pass "help_cmd: a tool declaring none captures exactly as before" \
    reg_q "$DHC" tool capture plaintool
expect_pass "help_cmd: ... with the first spelling that answered in the meta" \
    grep -q -- '/bin/plaintool --help$' "$DHC/docs/help/plaintool/0.4.0/meta"

reg_q "$DHC" tool add silenthelptool --help-cmd '--help all'
stderr_to "$DHC/silent.txt" "$DHC" tool capture silenthelptool
expect_fail "help_cmd: a declared spelling with no output fails the capture" \
    reg_q "$DHC" tool capture silenthelptool
expect_pass "help_cmd: ... and says so" \
    grep -q 'no-help-output' "$DHC/silent.txt"
expect_fail "help_cmd: ... and does NOT fall through to the default spelling" \
    test -e "$DHC/docs/help/silenthelptool/1.1.0/root.txt"
expect_fail "help_cmd: ... leaving nothing a later run would read as captured" \
    test -d "$DHC/docs/help/silenthelptool/1.1.0"

# An unsplittable help_cmd is its own cause. The manifest cannot hold one, so
# it is reached through the library. The expect_eq is what falsifies a
# fall-through (that returns "" and 1); the grep after it only pins that the
# existing capture survived.
expect_eq "help_cmd: an unsplittable spelling is its own named cause, and writes nothing" \
    "bad-help-command 0" "$(python3 -B -c '
import sys
sys.path.insert(0, sys.argv[1])
from reglib import tools
spec = tools.ToolSpec("plaintool", help_cmd="--help \"all")
version, written, cause = tools.capture(sys.argv[2], spec, force=True)
print(cause, len(written))' "$LIB" "$DHC")"
expect_pass "help_cmd: ... having destroyed no capture on the way to refusing" \
    grep -q -- '/bin/plaintool --help$' "$DHC/docs/help/plaintool/0.4.0/meta"

# A manifest edit does not rewrite a committed capture; the meta still says
# how the capture on disk was taken.
ROOT_BEFORE="$(cat "$AT/root.txt")"
python3 -B -c '
import sys
path = sys.argv[1]
with open(path, encoding="utf-8") as fh:
    lines = fh.read().splitlines(True)
with open(path, "w", encoding="utf-8") as fh:
    for line in lines:
        fh.write(line.replace("\t--help all", "\t-h") if line.startswith("abridgedtool\t") else line)
' "$DHC/.reg/tools"
expect_eq "recapture: the manifest edit really did change help_cmd" \
    "-h" "$(reg "$DHC" tool list --field help_cmd abridgedtool)"
reg_q "$DHC" tool capture abridgedtool
expect_eq "recapture: an existing capture is NOT rewritten by a manifest edit" \
    "$ROOT_BEFORE" "$(cat "$AT/root.txt")"
expect_pass "recapture: ... and the stale capture still says how it was taken" \
    grep -q -- '/bin/abridgedtool --help all$' "$AT/meta"

# tool show: how the capture on disk was actually taken.
reg "$DHC" tool show abridgedtool > "$DHC/show.txt" 2>&1
expect_pass "tool show: names the version, where the capture lives, and its files" \
    bash -c 'grep -q "docs/help/abridgedtool/3.2.1" "$0" && grep -q "root.txt" "$0"' "$DHC/show.txt"
expect_pass "tool show: DISPLAYS the recorded help argv" \
    grep -q -- 'abridgedtool --help all' "$DHC/show.txt"
expect_pass "tool show: ... including a subcommand's own argv" \
    grep -q -- 'abridgedtool cache --help' "$DHC/show.txt"
expect_fail "tool show: a tool with nothing captured is an error, not silence" \
    reg_q "$DHC" tool show silenthelptool
stderr_to "$DHC/showerr.txt" "$DHC" tool show silenthelptool
expect_pass "tool show: ... and it names the remedy" \
    grep -q 'reg tool capture silenthelptool' "$DHC/showerr.txt"

# An unparseable, argv-less or undecodable meta: no traceback, no confident
# answer, and a non-zero exit.
DHM="$(new_repo)"
mkdir -p "$DHM/docs/help/brokenmeta/1.0.0"
printf 'usage\n' > "$DHM/docs/help/brokenmeta/1.0.0/root.txt"
printf 'not frontmatter at all\n' > "$DHM/docs/help/brokenmeta/1.0.0/meta"
reg "$DHM" tool show brokenmeta > "$DHM/broken.txt" 2>&1
expect_fail "tool show: an unparseable meta does not traceback" \
    grep -q 'Traceback' "$DHM/broken.txt"
expect_pass "tool show: ... it says the meta could not be read" \
    grep -q 'meta' "$DHM/broken.txt"
expect_fail "tool show: ... and exits non-zero rather than claiming success" \
    reg_q "$DHM" tool show brokenmeta

mkdir -p "$DHM/docs/help/noargv/1.0.0"
printf 'usage\n' > "$DHM/docs/help/noargv/1.0.0/root.txt"
printf -- '---\ntool: noargv\nversion: "1.0.0"\n---\n' > "$DHM/docs/help/noargv/1.0.0/meta"
reg "$DHM" tool show noargv > "$DHM/noargv.txt" 2>&1
expect_pass "tool show: a meta with no argv SAYS so" \
    grep -q 'no argv recorded' "$DHM/noargv.txt"
expect_fail "tool show: ... and does not call that success" \
    reg_q "$DHM" tool show noargv

mkdir -p "$DHM/docs/help/binmeta/1.0.0"
printf 'usage\n' > "$DHM/docs/help/binmeta/1.0.0/root.txt"
printf -- '---\ntool: bin\xff\n---\n' > "$DHM/docs/help/binmeta/1.0.0/meta"
reg "$DHM" tool show binmeta > "$DHM/bin.txt" 2>&1
expect_fail "tool show: a non-UTF-8 meta does not traceback either" \
    grep -q 'Traceback' "$DHM/bin.txt"
expect_fail "tool show: ... and it too exits non-zero" \
    reg_q "$DHM" tool show binmeta

printf '\n=== tool add updates the fields you pass, and says which ===\n'

# ADR-0458: re-adding a declared tool updates only the columns passed.
DHU="$(new_repo)"
reg_q "$DHU" tool add curl
expect_eq "add-update: the tool starts with no help_cmd" \
    "" "$(reg "$DHU" tool list --field help_cmd curl)"
reg "$DHU" tool add curl --help-cmd '--help all' > "$DHU/upd.txt" 2>&1
expect_eq "add-update: re-adding with --help-cmd really SETS it" \
    "--help all" "$(reg "$DHU" tool list --field help_cmd curl)"
expect_pass "add-update: ... and says which field it changed" \
    grep -q 'help_cmd' "$DHU/upd.txt"
expect_pass "add-update: ... naming the tool it changed" \
    grep -q 'curl' "$DHU/upd.txt"
expect_pass "add-update: ... and the change line carries the old and new values" \
    grep -q -- "help_cmd (empty) -> '--help all'" "$DHU/upd.txt"

# An unpassed field is left alone. Column 2 is inert and no flag writes it, so
# a hand-written `pin` stands in for what an old manifest carries.
col2() { awk -F'\t' -v n="$2" '$1==n{print $2}' "$1/.reg/tools"; }
set_col2() { awk -F'\t' -v OFS='\t' -v n="$2" -v v="$3" '$1==n{$2=v}1' "$1/.reg/tools" > "$1/tools.tmp" && mv "$1/tools.tmp" "$1/.reg/tools"; }
reg_q "$DHU" tool add curl --note 'pinned for the flag check'
set_col2 "$DHU" curl pin
reg_q "$DHU" tool add curl --version-re 'curl ([0-9.]+)'
expect_eq "add-update: an unpassed field survives -- policy is still pin" \
    "pin" "$(col2 "$DHU" curl)"
expect_eq "add-update: ... and so is the note" \
    "pinned for the flag check" "$(reg "$DHU" tool list --field note curl)"
expect_eq "add-update: ... and help_cmd, set two adds ago" \
    "--help all" "$(reg "$DHU" tool list --field help_cmd curl)"
expect_eq "add-update: ... while the field that WAS passed changed" \
    "curl ([0-9.]+)" "$(reg "$DHU" tool list --field version_re curl)"

reg "$DHU" tool add curl > "$DHU/bare.txt" 2>&1
expect_eq "add-update: a bare re-add does not reset policy to the default" \
    "pin" "$(col2 "$DHU" curl)"
expect_eq "add-update: ... nor version_cmd" \
    "--version" "$(reg "$DHU" tool list --field version_cmd curl)"
expect_pass "add-update: ... and reports it as already declared" \
    grep -q 'already declared' "$DHU/bare.txt"
expect_fail "add-update: ... claiming no change it did not make" \
    grep -q 'help_cmd' "$DHU/bare.txt"

# "not given" and "given as empty" differ: `--help-cmd ''` clears the column.
reg_q "$DHU" tool add curl --help-cmd ''
expect_eq "add-update: an explicitly empty --help-cmd clears the column" \
    "" "$(reg "$DHU" tool list --field help_cmd curl)"
expect_eq "add-update: ... and clearing one field left the others alone" \
    "pin" "$(col2 "$DHU" curl)"

# The remedy `tool flags` prints.
reg_q "$DHU" tool add curl --sub any
expect_eq "add-update: --sub on a declared tool sets subcommands" \
    "any" "$(reg "$DHU" tool list --field subcommands curl)"
expect_eq "add-update: ... without disturbing its policy" \
    "pin" "$(col2 "$DHU" curl)"

reg "$DHU" tool add jq > "$DHU/new.txt" 2>&1
expect_pass "add-update: a new tool is still reported as added" \
    grep -q '1 added' "$DHU/new.txt"

# version_cmd has no argparse default, so it is pinned both ways on a tool
# declared with a NON-default value (the default would hold either way).
# `--version-cmd=X`: a dash-led value must be attached with `=`.
reg_q "$DHU" tool add terraform --version-cmd='-version'
set_col2 "$DHU" terraform pin
expect_eq "add-update: the terraform fixture really carries a NON-default version_cmd" \
    "-version" "$(reg "$DHU" tool list --field version_cmd terraform)"
reg_q "$DHU" tool add terraform --version-cmd='-v'
expect_eq "add-update: a passed --version-cmd really updates a declared tool" \
    "-v" "$(reg "$DHU" tool list --field version_cmd terraform)"
reg_q "$DHU" tool add terraform --sub plan
expect_eq "add-update: an unrelated --sub does NOT reset version_cmd to the default" \
    "-v" "$(reg "$DHU" tool list --field version_cmd terraform)"
expect_eq "add-update: ... while the --sub it DID name took effect" \
    "plan" "$(reg "$DHU" tool list --field subcommands terraform)"
expect_eq "add-update: ... and policy survived the same call" \
    "pin" "$(col2 "$DHU" terraform)"

# Passed-and-identical is not a change.
reg "$DHU" tool add terraform --version-cmd='-v' > "$DHU/same.txt" 2>&1
expect_fail "add-update: re-passing an IDENTICAL value claims no update" \
    grep -q 'field(s) updated' "$DHU/same.txt"
expect_fail "add-update: ... and prints no change line for it" \
    grep -q 'version_cmd' "$DHU/same.txt"

test_summary
