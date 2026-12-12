#!/usr/bin/env bash
# Description: Unit tests for `reg tool` -- the external-tool contract subsystem.
#
# Pins: the positional .reg/tools format round-trips; a probe that finds no
# version never becomes one; capture writes a finished tree or nothing; and
# `reg tool flags` stays advisory (ASMP-0118). The rationale lives in the
# records named beside each section.
#
# Split in three so the parallel runner is not left waiting on one long suite:
# tests/test_reg_tools_flags.sh and tests/test_reg_tools_scan.sh carry on from
# here, on the setup in tests/_tools_lib.sh.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
# shellcheck source=./_tools_lib.sh
source "$TEST_DIR/_tools_lib.sh"

printf '\n=== manifest parsing ===\n'

D="$(new_repo)"
expect_pass "tool add: creates .reg/tools" \
    reg_q "$D" tool add jq
expect_pass "tool add: the manifest file exists" \
    test -f "$D/.reg/tools"
expect_pass "tool add: a new tool's inert column 2 is written as 'any'" \
    grep -qP '^jq\tany\t' "$D/.reg/tools"

# `note` is the LAST column and joined to end of line, so it may contain tabs.
printf 'dssp\tunversioned\t-\t-\t-\t-\tno version; flags stable\tsince 4.0\n' >> "$D/.reg/tools"
expect_eq "manifest: note is joined to end-of-line, tabs and all" \
    "no version; flags stable	since 4.0" "$(reg "$D" tool list --field note dssp)"
expect_eq "manifest: '-' means the field is empty" \
    "" "$(reg "$D" tool list --field version_cmd dssp)"

reg_q "$D" tool add jq
expect_eq "tool add: is idempotent -- jq is declared exactly once" \
    "1" "$(grep -c '^jq\b' "$D/.reg/tools")"

expect_fail "tool list: an unknown --field is refused, not printed as empty" \
    reg_q "$D" tool list --field nonesuch jq
expect_fail "tool list: --field with no NAME is a usage error, not a table" \
    reg_q "$D" tool list --field note
expect_eq "tool list: a bare row is the name alone, no trailing blanks" \
    "jq" "$(reg "$D" tool list | grep '^jq')"
expect_eq "tool list: the note column follows the padded name after one space" \
    "dssp               -- no version; flags stable	since 4.0" "$(reg "$D" tool list | grep '^dssp')"

printf '\n=== a malformed line is reported and skipped, never guessed at ===\n'

# ADR-0457. A single-column line is legal only when it is a valid tool name.
DB="$(new_repo)"
reg_q "$DB" tool add jq
printf 'garbage-with-no-tabs-but-a-space here\n' >> "$DB/.reg/tools"
expect_pass "malformed line: does not crash the parser" \
    reg_q "$DB" tool list
expect_pass "malformed line: is REPORTED on stderr" \
    wrote_stderr "$DB" tool list
expect_fail "malformed line: does NOT become a declared tool" \
    reg_q "$DB" tool list 'garbage-with-no-tabs-but-a-space here'
expect_pass "malformed line: the well-formed lines still parse" \
    reg_q "$DB" tool list jq

# The same rule at write time, in a CLEAN sandbox: against DB the
# refuse-to-write guard fires first and these could not fail.
DN="$(new_repo)"
reg_q "$DN" tool add jq
expect_fail "tool add: refuses a name the parser could not read back" \
    reg_q "$DN" tool add 'bad name'
expect_fail "tool add: the refused name was not written" \
    grep -q 'bad name' "$DN/.reg/tools"

DC="$(new_repo)"
printf 'ripgrep\n' >> "$DC/.reg/tools"
expect_eq "bare valid name: legal, and means every default" \
    "--version" "$(reg "$DC" tool list --field version_cmd ripgrep)"

# add_tools rewrites from what it parsed, so writing would DELETE the bad line.
BEFORE="$(cat "$DB/.reg/tools")"
expect_fail "tool add: refuses to write over a line it could not parse" \
    reg_q "$DB" tool add curl
expect_eq "tool add: the refused write left the manifest byte-identical" \
    "$BEFORE" "$(cat "$DB/.reg/tools")"

printf '\n=== dump -> load round-trips every field ===\n'

# The property, not one instance: version_cmd absent means "--version" and `-`
# means "no version command", and the next asymmetric column fails here too.
expect_pass "round-trip: dump_tools -> load_tools preserves every field" \
    python3 -B -c '
import os, sys, tempfile
sys.path.insert(0, sys.argv[1])
from reglib import tools

specs = [
    tools.ToolSpec("bare"),
    tools.ToolSpec("nover", "unversioned", "", (), "", "", ""),
    tools.ToolSpec("middash", "any", "", (), "", "", "no version; flags stable"),
    tools.ToolSpec("tabnote", "pin", "-V", ("a", "b"), "v([0-9.]+)", "", "one\ttwo"),
    tools.ToolSpec("helpall", "any", "--version", (), "", "--help all", ""),
    tools.ToolSpec("helpnote", "pin", "-V", ("a",), "", "-h full", "both columns"),
    tools.ToolSpec("noteonly", "any", "--version", (), "", "", "a note, no help_cmd"),
]
root = tempfile.mkdtemp()
os.makedirs(os.path.join(root, ".reg"))
with open(os.path.join(root, tools.TOOLS_PATH), "w", encoding="utf-8") as fh:
    fh.write(tools.dump_tools(specs))
back, errors = tools.load_tools(root)
if errors:
    print("unexpected errors: %r" % (errors,)); sys.exit(1)
want = dict((s.name, s) for s in specs)
got = dict((s.name, s) for s in back)
if sorted(want) != sorted(got):
    print("name set differs: %r vs %r" % (sorted(want), sorted(got))); sys.exit(1)
for name in sorted(want):
    if want[name] != got[name]:
        print("%s: %r != %r" % (name, want[name], got[name])); sys.exit(1)
' "$LIB"

# The same asymmetry, reached through the CLI.
DV="$(new_repo)"
reg_q "$DV" tool add jq
printf 'nover\tunversioned\t-\n' >> "$DV/.reg/tools"
expect_eq "explicit-empty version_cmd: reads as empty" \
    "" "$(reg "$DV" tool list --field version_cmd nover)"
reg_q "$DV" tool add curl
expect_eq "explicit-empty version_cmd: survives an unrelated tool add" \
    "" "$(reg "$DV" tool list --field version_cmd nover)"
reg_q "$DV" tool add quiet --version-cmd ''
expect_eq "explicit-empty version_cmd: is expressible from the CLI at all" \
    "" "$(reg "$DV" tool list --field version_cmd quiet)"

printf '\n=== a separator inside a field cannot fabricate structure ===\n'

# FLBK-0121: a newline would start a phantom line, a tab a phantom column.
D2="$(new_repo)"
reg_q "$D2" tool add real --note "$(printf 'first line\nPHANTOM\tany')"
expect_eq "note with a newline: still exactly one manifest line for it" \
    "1" "$(grep -c '^real' "$D2/.reg/tools")"
expect_fail "note with a newline: no phantom tool is declared" \
    reg_q "$D2" tool list PHANTOM

reg_q "$D2" tool add tabby --version-cmd "$(printf 'a\tb')"
expect_eq "tab in a non-final field: collapsed, not split into a new column" \
    "a b" "$(reg "$D2" tool list --field version_cmd tabby)"
expect_eq "tab in a non-final field: the next column stays empty" \
    "" "$(reg "$D2" tool list --field subcommands tabby)"

printf '\n=== absent vs unreadable are different facts ===\n'

# ADR-0457: no manifest is silent; an unreadable or undecodable one is an error.
D3="$(new_repo)"
expect_fail "absent manifest: reports nothing on stderr" \
    wrote_stderr "$D3" tool list
expect_pass "absent manifest: still exits 0" \
    reg_q "$D3" tool list

D4="$(new_repo)"
reg_q "$D4" tool add jq
printf 'bad\xffname\tany\n' >> "$D4/.reg/tools"
stderr_to "$D4/err.txt" "$D4" tool list
expect_fail "non-UTF-8 manifest: no traceback" \
    grep -q 'Traceback' "$D4/err.txt"
expect_pass "non-UTF-8 manifest: reported on stderr" \
    test -s "$D4/err.txt"

reg_q "$D3" tool add jq
chmod 000 "$D3/.reg/tools"
if [[ "$(id -u)" -eq 0 ]]; then
    printf '  - skipped (running as root; chmod 000 does not bite)\n'
else
    expect_pass "unreadable manifest: REPORTED, never read as 'no tools declared'" \
        wrote_stderr "$D3" tool list
    stderr_to "$D3/err.txt" "$D3" tool add zzz
    expect_fail "tool add on an unreadable manifest: no traceback" \
        grep -q 'Traceback' "$D3/err.txt"
fi
chmod 644 "$D3/.reg/tools"

# add_tools' own refuse-to-write guard, through a READABLE manifest: under
# chmod 000 load_tools raises first and the guard is never reached.
D5="$(new_repo)"
reg_q "$D5" tool add jq
printf 'garbage-with-no-tabs-but-a-space here\n' >> "$D5/.reg/tools"
stderr_to "$D5/err.txt" "$D5" tool add zzz
expect_fail "tool add over a malformed line: no traceback" \
    grep -q 'Traceback' "$D5/err.txt"
expect_pass "tool add over a malformed line: reports the reason it refused" \
    grep -q 'left unchanged' "$D5/err.txt"
expect_fail "tool add over a malformed line: wrote nothing" \
    grep -q '^zzz' "$D5/.reg/tools"

printf '\n=== version probing refuses to guess ===\n'

DP="$(new_repo)"

fake_tool "$DP" faketool "faketool 2.14.3 (compiled 2026-01-01) [x86_64-linux]" \
    "Usage: faketool [--input FILE] [--output FILE] [--jobs N]"

# Prints no version at all.
cat > "$DP/bin/mutetool" <<'EOF'
#!/usr/bin/env bash
echo "mutetool: a tool with opinions and no version"
EOF
chmod +x "$DP/bin/mutetool"

use_sandbox_path "$DP"

expect_eq "probe: extracts a dotted version from a banner" \
    "2.14.3" "$(reg "$DP" tool probe faketool 2>/dev/null)"

# No version in the output must never become 'unknown' or '0.0.0' (ASMP-0113).
expect_eq "probe: no version in output yields nothing, never a placeholder" \
    "" "$(reg "$DP" tool add mutetool --quiet; reg "$DP" tool probe mutetool 2>/dev/null)"
expect_fail "probe: an unversionable tool exits non-zero" \
    reg_q "$DP" tool probe mutetool
expect_fail "probe: a tool that is not installed exits non-zero" \
    reg_q "$DP" tool probe nosuchtool-xyz

# `with ([a-z]+)` captures "opinions", proving group 1 is what is used.
cp "$DP/bin/mutetool" "$DP/bin/mutetool2"
reg_q "$DP" tool add mutetool2 --version-re 'with ([a-z]+)'
expect_eq "probe: version_re override is honoured, capturing group 1" \
    "opinions" "$(reg "$DP" tool probe mutetool2 2>/dev/null)"

printf '\n=== the probe'"'"'s settled decisions, each pinned so reversing it goes red ===\n'

# A tool runs with stdin closed, both streams read and replacement decoding,
# under the probe timeout.
DT="$(new_repo)"

cat > "$DT/bin/errtool" <<'EOF'
#!/usr/bin/env bash
echo "errtool 9.8.7" >&2
EOF

# Hangs past the deadline and never prints a version.
cat > "$DT/bin/sleeptool" <<'EOF'
#!/usr/bin/env bash
sleep 30
EOF

# Reads stdin to EOF before saying anything.
cat > "$DT/bin/stdintool" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
echo "stdintool 4.5.6"
EOF

# A latin-1 (c) in the banner.
cat > "$DT/bin/latintool" <<'EOF'
#!/usr/bin/env bash
printf 'latintool 3.1.4 Copyright \xa9 2020\n'
EOF

# Prints a version the DEFAULT regex reads fine; the point is the override.
cat > "$DT/bin/opttool" <<'EOF'
#!/usr/bin/env bash
echo "mytool 1.2.3"
EOF

chmod +x "$DT/bin/errtool" "$DT/bin/sleeptool" "$DT/bin/stdintool" \
         "$DT/bin/latintool" "$DT/bin/opttool"
use_sandbox_path "$DT"

expect_eq "probe: a banner printed only to stderr is still read" \
    "9.8.7" "$(reg "$DT" tool probe errtool 2>/dev/null)"

# The timeout must BOUND the wait, not merely exist as a constant. Bounded at 1s
# through REG_PROBE_TIMEOUT, so the suite does not sit out the full five; the
# default itself is pinned by the next assertion.
SECONDS=0
REG_PROBE_TIMEOUT=1 stderr_to "$DT/timeout.txt" "$DT" tool probe sleeptool
PROBE_ELAPSED=$SECONDS
expect_pass "probe: PROBE_TIMEOUT bounds the wait (a 30s tool returns in under 15s)" \
    test "$PROBE_ELAPSED" -lt 15
expect_eq "probe: PROBE_TIMEOUT is 5 seconds" \
    "5" "$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); from reglib import tools; print(tools.PROBE_TIMEOUT)' "$LIB")"

expect_pass "probe: a hung tool reports 'timeout', a cause of its own" \
    grep -q 'timeout' "$DT/timeout.txt"
expect_fail "probe: a hung tool is NOT collapsed into 'probe-failed'" \
    grep -q 'probe-failed' "$DT/timeout.txt"

# stdin is an open pipe that outlives the timeout; a run whose own stdin is
# /dev/null would not notice a missing stdin=DEVNULL.
expect_eq "probe: a tool that reads stdin gets EOF, not the caller's stdin" \
    "4.5.6" "$(reg "$DT" tool probe stdintool 2>/dev/null < <(sleep 15))"

stderr_to "$DT/latin.txt" "$DT" tool probe latintool
expect_fail "probe: a non-UTF-8 banner does not stack-trace" \
    grep -q 'Traceback' "$DT/latin.txt"
expect_eq "probe: a non-UTF-8 banner still yields its version" \
    "3.1.4" "$(reg "$DT" tool probe latintool 2>/dev/null)"

# An optional leading group that does not participate must not reach .strip().
reg_q "$DT" tool add opttool --version-re '(alpha)?\s*(\d+\.\d+)'
stderr_to "$DT/opt.txt" "$DT" tool probe opttool
expect_fail "probe: a non-participating optional group does not stack-trace" \
    grep -q 'Traceback' "$DT/opt.txt"
expect_eq "probe: the first PARTICIPATING group is used, not group 1 blindly" \
    "1.2" "$(reg "$DT" tool probe opttool 2>/dev/null)"

printf '\n=== the probe names what went wrong, and never swallows it ===\n'

DE="$(new_repo)"

cat > "$DE/bin/faketool" <<'EOF'
#!/usr/bin/env bash
echo "faketool 2.14.3"
EOF

# Would print a version if asked, so a failure cannot read as "not installed".
cat > "$DE/bin/quiettool" <<'EOF'
#!/usr/bin/env bash
echo "quiettool 9.9.9"
EOF

# Answers only when its one argument arrives intact, spaces and all.
cat > "$DE/bin/spacetool" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "--mode" && "$2" == "two words" ]]; then
    echo "spacetool 7.7.7"
else
    echo "spacetool: bad arguments"
fi
EOF

chmod +x "$DE/bin/faketool" "$DE/bin/quiettool" "$DE/bin/spacetool"
use_sandbox_path "$DE"

# ADR-0473: `probe` reports the manifest's parse errors as `tool list` does.
reg_q "$DE" tool add faketool
printf 'garbage-with-no-tabs-but-a-space here\n' >> "$DE/.reg/tools"
stderr_to "$DE/err.txt" "$DE" tool probe faketool
expect_pass "probe: a malformed manifest line is REPORTED, not swallowed" \
    grep -q 'not a tool name' "$DE/err.txt"
expect_eq "probe: probing still proceeds -- an unreadable line is not a dead end" \
    "2.14.3" "$(reg "$DE" tool probe faketool 2>/dev/null)"

DQ="$(new_repo)"
cp "$DE/bin/quiettool" "$DQ/bin/quiettool"
cp "$DE/bin/spacetool" "$DQ/bin/spacetool"
chmod +x "$DQ/bin/quiettool" "$DQ/bin/spacetool"
use_sandbox_path "$DQ"

# faketool exists in earlier sandboxes and not in DQ's: use_sandbox_path's control.
expect_fail "PATH: an earlier section's fake tool is NOT reachable from this one" \
    reg_q "$DQ" tool probe faketool

# "the declaration switched the probe off" is not "the tool answered nothing".
reg_q "$DQ" tool add quiettool --version-cmd ''
stderr_to "$DQ/nvc.txt" "$DQ" tool probe quiettool
expect_pass "probe: a declaration with no version command says so, in its own cause" \
    grep -q 'no-version-command' "$DQ/nvc.txt"
expect_fail "probe: ... and is not collapsed into no-version-in-output" \
    grep -q 'no-version-in-output' "$DQ/nvc.txt"

reg_q "$DQ" tool add spacetool --version-cmd '--mode "two words"'
expect_eq "probe: a quoted version-cmd argument survives as ONE argument" \
    "7.7.7" "$(reg "$DQ" tool probe spacetool 2>/dev/null)"

# Empty output after a successful exec, a failed exec and an unsplittable
# declaration are three causes, and none collapses into another.
DS="$(new_repo)"
cat > "$DS/bin/silenttool" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
# A shebang naming an interpreter that is not there: the exec itself fails.
printf '#!/nonexistent/interpreter\necho unreachable\n' > "$DS/bin/oserrtool"
cat > "$DS/bin/quotetool" <<'EOF'
#!/usr/bin/env bash
echo "quotetool 1.0.0"
EOF
cat > "$DS/bin/fasttool" <<'EOF'
#!/usr/bin/env bash
echo "fasttool 1.0.0"
EOF
cat > "$DS/bin/escapetool" <<'EOF'
#!/usr/bin/env bash
echo "escapetool ../../escape"
EOF
chmod +x "$DS/bin/silenttool" "$DS/bin/oserrtool" "$DS/bin/quotetool" \
    "$DS/bin/fasttool" "$DS/bin/escapetool"
use_sandbox_path "$DS"

stderr_to "$DS/silent.txt" "$DS" tool probe silenttool
expect_pass "probe: empty output after a successful exec is no-version-in-output" \
    grep -q 'no-version-in-output' "$DS/silent.txt"
expect_fail "probe: ... and is not collapsed into probe-failed" \
    grep -q 'probe-failed' "$DS/silent.txt"

stderr_to "$DS/oserr.txt" "$DS" tool probe oserrtool
expect_pass "probe: an exec that raises OSError IS probe-failed" \
    grep -q 'probe-failed' "$DS/oserr.txt"
expect_fail "probe: ... and is not misreported as no-version-in-output" \
    grep -q 'no-version-in-output' "$DS/oserr.txt"

printf 'quotetool\tany\t--version "unbalanced\n' >> "$DS/.reg/tools"
stderr_to "$DS/quote.txt" "$DS" tool probe quotetool
expect_pass "probe: an unparseable version_cmd is bad-version-command" \
    grep -q 'bad-version-command' "$DS/quote.txt"
expect_fail "probe: ... and not probe-failed" \
    grep -q 'probe-failed' "$DS/quote.txt"

# A version that cannot be a directory name: capture refuses it.
printf 'escapetool\tany\t--version\t-\tescapetool (\\S+)\n' >> "$DS/.reg/tools"
expect_eq "probe: the version_re really does read a path-unsafe version" \
    "../../escape" "$(reg "$DS" tool probe escapetool 2>/dev/null)"
expect_fail "capture: a path-unsafe version is refused" \
    reg_q "$DS" tool capture escapetool
expect_fail "capture: ... and nothing is written under docs/help/escapetool" \
    test -e "$DS/docs/help/escapetool"

# REG_PROBE_TIMEOUT: a bad value is ignored and REPORTED, by the
# commands that spend the budget, never printed from an import.
expect_eq "probe: REG_PROBE_TIMEOUT overrides the default" \
    "1.5" "$(REG_PROBE_TIMEOUT=1.5 python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); from reglib import tools; print(tools.PROBE_TIMEOUT)' "$LIB")"
expect_eq "probe: ... and a nonsense value falls back to the default" \
    "5" "$(REG_PROBE_TIMEOUT=5s python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); from reglib import tools; print(tools.PROBE_TIMEOUT)' "$LIB" 2>/dev/null)"
expect_eq "probe: ... and importing the library prints NOTHING" \
    "" "$(REG_PROBE_TIMEOUT=5s python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); from reglib import tools' "$LIB" 2>&1 >/dev/null)"
expect_pass "probe: ... while a command that spends the budget does report it" \
    bash -c 'err=$(REG_PROBE_TIMEOUT=5s python3 -B "$1" --root "$2" tool probe fasttool 2>&1 >/dev/null); grep -q "REG_PROBE_TIMEOUT" <<<"$err"' _ "$REG" "$DS"
expect_eq "hook: ... and the hook stays silent, as its every failure mode is" \
    "" "$(printf '%s' '{"hook_event_name":"PostToolUse","tool_input":{"file_path":"src/app.py"}}' | REG_PROBE_TIMEOUT=5s python3 -B "$REG_CLI" --root "$DS" hook 2>&1 >/dev/null)"

printf '\n=== capture writes a versioned tree, or refuses ===\n'

DCAP="$(new_repo)"

# Answers --version, its own --help, and --help for two subcommand paths;
# `cache delete` arrives as two words.
cat > "$DCAP/bin/faketool" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "--version ")     echo "faketool 2.14.3" ;;
  "--help ")        echo "Usage: faketool [--input FILE] [--output FILE] [--jobs N]" ;;
  "cache --help")   echo "Usage: faketool cache [--purge] [--size N]" ;;
  "cache delete")   echo "Usage: faketool cache delete [--all] [--older-than D]" ;;
  *) echo "unknown"; exit 2 ;;
esac
EOF

# No readable version, so no directory name: it must be refused, never filed
# under `unknown/`.
cat > "$DCAP/bin/mutetool" <<'EOF'
#!/usr/bin/env bash
echo "mutetool: a tool with opinions and no version"
EOF

# No --help; -h is the only spelling that answers, and the meta records it.
cat > "$DCAP/bin/dashtool" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  --version) echo "dashtool 1.0.2" ;;
  -h)        echo "usage: dashtool [-q] [-o FILE]" ;;
  *)         exit 1 ;;
esac
EOF

# ~600K of help: past CAPTURE_MAX_BYTES (CONS-0109).
cat > "$DCAP/bin/bigtool" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  --version) echo "bigtool 0.9.1" ;;
  *) for i in $(seq 1 12000); do
         printf '  --flag-%05d   pad pad pad pad pad pad pad pad pad\n' "$i"
     done ;;
esac
EOF

# The version becomes a PATH COMPONENT; reachable through a version_re override.
cat > "$DCAP/bin/eviltool" <<'EOF'
#!/usr/bin/env bash
echo "eviltool ../../../etc 1.0"
EOF

chmod +x "$DCAP/bin/faketool" "$DCAP/bin/mutetool" "$DCAP/bin/dashtool" \
         "$DCAP/bin/bigtool" "$DCAP/bin/eviltool"
use_sandbox_path "$DCAP"

FT="$DCAP/docs/help/faketool/2.14.3"

reg_q "$DCAP" tool add faketool --sub cache --sub "cache delete"
expect_pass "capture: succeeds for an installed tool" \
    reg_q "$DCAP" tool capture faketool
expect_pass "capture: root.txt, under the PROBED version, holds the tool's own help" \
    grep -q 'Usage: faketool \[--input' "$FT/root.txt"
expect_pass "capture: a one-word subcommand gets its own file" \
    test -f "$FT/cache.txt"
expect_pass "capture: a SPACED subcommand flattens to one file holding its help" \
    grep -q 'faketool cache delete' "$FT/cache-delete.txt"
# The digest must be OF the file: a constant would satisfy `grep sha256:`.
expect_pass "capture: the recorded sha256 is that file's own digest" \
    grep -q "root.txt:$(sha256sum "$FT/root.txt" | cut -d' ' -f1)" "$FT/meta"
expect_eq "capture: captured_versions() reports the version just written" \
    "2.14.3" "$(python3 -B -c '
import sys
sys.path.insert(0, sys.argv[1])
from reglib import tools
print(",".join(tools.captured_versions(sys.argv[2], "faketool")))' "$LIB" "$DCAP")"

# An already-captured version is a no-op; --force recaptures.
rm -f "$FT/root.txt"
reg_q "$DCAP" tool capture faketool
expect_fail "capture: an already-captured version is a no-op, not a rewrite" \
    test -f "$FT/root.txt"
expect_pass "capture: --force recaptures over an existing version" \
    reg_q "$DCAP" tool capture faketool --force
expect_pass "capture: ... and the file is back" \
    test -f "$FT/root.txt"

expect_pass "capture: falls through the help spellings until one answers" \
    reg_q "$DCAP" tool capture dashtool
expect_pass "capture: the meta records the spelling that actually worked" \
    grep -q -- '/bin/dashtool -h$' "$DCAP/docs/help/dashtool/1.0.2/meta"
expect_fail "capture: ... and not the one that was tried first and failed" \
    grep -q -- '/bin/dashtool --help' "$DCAP/docs/help/dashtool/1.0.2/meta"

expect_fail "capture: an unversionable tool is REFUSED, not captured" \
    reg_q "$DCAP" tool capture mutetool
expect_fail "capture: ... no 'unknown' directory was created" \
    test -d "$DCAP/docs/help/mutetool/unknown"
expect_fail "capture: ... nor any directory for it under another name" \
    test -d "$DCAP/docs/help/mutetool"

# CONS-0109: a cap, never a truncation, and nothing left that looks captured.
stderr_to "$DCAP/big.txt" "$DCAP" tool capture bigtool
expect_pass "capture: oversized help is refused loudly, on stderr" \
    grep -q 'too-large' "$DCAP/big.txt"
expect_fail "capture: an oversized capture exits non-zero" \
    reg_q "$DCAP" tool capture bigtool
expect_fail "capture: ... not even the directory that would look captured" \
    test -d "$DCAP/docs/help/bigtool/0.9.1"
expect_eq "capture: CAPTURE_MAX_BYTES is 512K" \
    "524288" "$(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); from reglib import tools; print(tools.CAPTURE_MAX_BYTES)' "$LIB")"

reg_q "$DCAP" tool add eviltool --version-re '(\.\./\S+)'
expect_fail "capture: a version carrying a path separator is refused" \
    reg_q "$DCAP" tool capture eviltool
expect_fail "capture: ... and nothing was written outside docs/help" \
    test -e "$DCAP/etc"

# ADR-0149: a meta the frontmatter subset cannot read back is refused
# as write-failed, and the help files already written go with it. A TAB in the
# banner is the vehicle, since the subset refuses a tab in every spelling.
fake_tool "$DCAP" tabtool "$(printf 'tabtool 3.1.0\tbeta')" "usage: tabtool [-x]"
reg_q "$DCAP" tool add tabtool
stderr_to "$DCAP/tabmeta.txt" "$DCAP" tool capture tabtool
expect_fail "capture: a meta this parser could not read back is refused" \
    reg_q "$DCAP" tool capture tabtool
expect_pass "capture: ... reported as a write failure" \
    grep -q 'write-failed' "$DCAP/tabmeta.txt"
expect_fail "capture: ... not raised as a traceback" \
    grep -q 'Traceback' "$DCAP/tabmeta.txt"
expect_fail "capture: ... and the half-written directory is gone" \
    test -d "$DCAP/docs/help/tabtool/3.1.0"

# The other side of the same gate: a gate that refused everything would pass
# the four above.
fake_tool "$DCAP" quotetool 'quotetool 3.1.0 "beta"' "usage: quotetool [-x]"
reg_q "$DCAP" tool add quotetool
expect_pass "capture: a banner ENDING in a quote is captured, not refused" \
    reg_q "$DCAP" tool capture quotetool
expect_pass "capture: ... and reg tool show reads the sidecar back" \
    reg_q "$DCAP" tool show quotetool

expect_fail "capture: a name the manifest could never hold is refused" \
    reg_q "$DCAP" tool capture 'bad name'
# A CLEAN sandbox: in DCAP, eviltool makes --all exit non-zero too, so a bare
# `capture` silently meaning --all would still pass.
DCAP2="$(new_repo)"
stderr_to "$DCAP2/usage.txt" "$DCAP2" tool capture
expect_fail "capture: naming nothing is a usage error, not a silent --all" \
    reg_q "$DCAP2" tool capture
expect_pass "capture: ... and it says which two forms are on offer" \
    grep -q 'name a tool, or pass --all' "$DCAP2/usage.txt"
expect_pass "capture: --all over a manifest with nothing in it is a clean no-op" \
    reg_q "$DCAP2" tool capture --all

# A name declared TWICE (lint allows it): `capture <name>` acts on every
# matching spec. stderr is kept, so a parse error cannot hide behind the count.
DDUP="$(new_repo)"
fake_tool "$DDUP" duptool "duptool 1.0.0" "Usage: duptool [--x]"
printf 'duptool\tany\t--version\nduptool\tany\t--version\n' >> "$DDUP/.reg/tools"
DUP_OUT="$(PATH="$DDUP/bin:$PATH" reg "$DDUP" tool capture duptool 2>"$DDUP/dup.err")"
expect_eq "capture: a name declared twice is captured once per matching spec" \
    "2" "$(grep -c '^  ok      duptool ' <<<"$DUP_OUT")"
expect_fail "capture: ... and stderr carries no 'reg:' error line" \
    grep -q '^reg:' "$DDUP/dup.err"

printf '\n=== capture leaves no half-written state, and no unread decisions ===\n'

DFIX="$(new_repo)"

# Help (not the banner) carrying a latin-1 byte: _run_help is a second
# subprocess call site and needs the probe's protections of its own.
cat > "$DFIX/bin/latinhelp" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  --version) echo "latinhelp 3.1.4" ;;
  *)         printf 'usage: latinhelp [-x]   Copyright \xa9 2020\n' ;;
esac
EOF

# Reads stdin to EOF before printing its help.
cat > "$DFIX/bin/stdinhelp" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  --version) echo "stdinhelp 1.0.0" ;;
  *)         cat >/dev/null; echo "usage: stdinhelp [--quiet]" ;;
esac
EOF

# A readable version and no help spelling at all.
cat > "$DFIX/bin/nohelptool" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  --version) echo "nohelptool 5.5.5" ;;
  *)         exit 1 ;;
esac
EOF

# Trailing whitespace, a blank line and no final newline: what the
# pre-commit whitespace fixers would rewrite.
cat > "$DFIX/bin/wstool" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  --version) echo "wstool 2.0.0" ;;
  *)         printf 'usage: wstool [-a]   \n\n  --flag   pads to here   \nno final newline' ;;
esac
EOF

# Used for the mid-write failure and for the completion marker.
cat > "$DFIX/bin/wtool" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "--version ")   echo "wtool 7.0.0" ;;
  "cache --help") echo "usage: wtool cache [--purge]" ;;
  *)              echo "usage: wtool [--go]" ;;
esac
EOF

# Declared with two subcommands, then with one: the dropped one's file must go.
cat > "$DFIX/bin/prunetool" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
  "--version ")    echo "prunetool 4.0.0" ;;
  "cache --help")  echo "usage: prunetool cache" ;;
  "remote --help") echo "usage: prunetool remote" ;;
  *)               echo "usage: prunetool" ;;
esac
EOF

# Two declarations that slug onto ONE filename.
cat > "$DFIX/bin/colltool" <<'EOF'
#!/usr/bin/env bash
echo "colltool 1.1.1"
EOF

chmod +x "$DFIX/bin/latinhelp" "$DFIX/bin/stdinhelp" "$DFIX/bin/nohelptool" \
         "$DFIX/bin/wstool" "$DFIX/bin/wtool" "$DFIX/bin/prunetool" \
         "$DFIX/bin/colltool"
use_sandbox_path "$DFIX"

stderr_to "$DFIX/latin.txt" "$DFIX" tool capture latinhelp
expect_fail "capture: help carrying a latin-1 byte does not stack-trace" \
    grep -q 'Traceback' "$DFIX/latin.txt"
expect_pass "capture: ... and is captured rather than lost" \
    test -f "$DFIX/docs/help/latinhelp/3.1.4/root.txt"

# `2>/dev/null` on the sleep, not on reg: otherwise the process substitution
# holds this suite's stderr open for 15s after it exits. Its stdout stays on
# the fifo, which is the point of the fixture.
SECONDS=0
reg_q "$DFIX" tool capture stdinhelp < <(sleep 15 2>/dev/null)
STDIN_ELAPSED=$SECONDS
expect_pass "capture: a tool whose HELP reads stdin gets EOF, not the caller's" \
    test -f "$DFIX/docs/help/stdinhelp/1.0.0/root.txt"
expect_pass "capture: ... and does not spend a timeout per help spelling" \
    test "$STDIN_ELAPSED" -lt 10

stderr_to "$DFIX/nohelp.txt" "$DFIX" tool capture nohelptool
expect_pass "capture: a tool with a version and no help says no-help-output" \
    grep -q 'no-help-output' "$DFIX/nohelp.txt"
expect_fail "capture: ... exits non-zero" \
    reg_q "$DFIX" tool capture nohelptool
expect_fail "capture: ... and writes no directory holding only a meta" \
    test -d "$DFIX/docs/help/nohelptool/5.5.5"

# The capture is byte-exact foreign output, and its sha256 is of those bytes
# (ADR-0106).
reg_q "$DFIX" tool capture wstool
"$DFIX/bin/wstool" --help > "$DFIX/wstool.expected" 2>&1
expect_pass "capture: the stored help is byte-identical to what the tool printed" \
    cmp -s "$DFIX/wstool.expected" "$DFIX/docs/help/wstool/2.0.0/root.txt"
expect_pass "capture: trailing whitespace survives the round-trip" \
    grep -q ' $' "$DFIX/docs/help/wstool/2.0.0/root.txt"
expect_pass "capture: a missing final newline survives the round-trip" \
    test -n "$(tail -c 1 "$DFIX/docs/help/wstool/2.0.0/root.txt")"
expect_pass "capture: the recorded digest matches those exact bytes" \
    grep -q "root.txt:$(sha256sum "$DFIX/docs/help/wstool/2.0.0/root.txt" | cut -d' ' -f1)" \
        "$DFIX/docs/help/wstool/2.0.0/meta"

# ADR-0106. Each hook block is read from its "- id:" line to the next one, so
# an `exclude:` need not sit on the line after the id.
expect_pass "pre-commit: docs/help/ is excluded from BOTH whitespace fixers" \
    python3 -B -c '
import re, sys

lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
starts = []
for i, line in enumerate(lines):
    m = re.match(r"\s*- id:\s*(\S+)", line)
    if m:
        starts.append((i, m.group(1)))

blocks = {}
for n, (i, name) in enumerate(starts):
    end = starts[n + 1][0] if n + 1 < len(starts) else len(lines)
    blocks.setdefault(name, []).append(lines[i + 1:end])

missing = []
for hook in ("end-of-file-fixer", "trailing-whitespace"):
    bodies = blocks.get(hook)
    if not bodies:
        missing.append("%s: hook is not configured at all" % hook)
        continue
    # Every block carrying this id must carry the exclusion, not just one.
    for body in bodies:
        excludes = [line.split("exclude:", 1)[1].strip()
                    for line in body if line.strip().startswith("exclude:")]
        if not excludes:
            missing.append("%s: no exclude line at all" % hook)
        elif not any("docs/help/" in e for e in excludes):
            missing.append("%s: exclude does not cover docs/help/: %s"
                           % (hook, "; ".join(excludes)))

for problem in missing:
    print(problem)
sys.exit(1 if missing else 0)
' "$REPO_ROOT/.pre-commit-config.yaml"

# A meta is committed, so a binary under $HOME is recorded as `~/...`: no
# username in history, and the same capture on two machines agrees.
DHOME="$(new_repo)"
fake_tool "$DHOME" hometool "hometool 1.0.0" "Usage: hometool [--only]"
use_sandbox_path "$DHOME"
reg_q "$DHOME" tool add hometool
HOME="$DHOME" reg_q "$DHOME" tool capture hometool
HOMETOOL_META="$DHOME/docs/help/hometool/1.0.0/meta"
expect_pass "capture: the home-relative fixture really wrote a meta" \
    test -f "$HOMETOOL_META"
expect_pass 'capture: a binary under $HOME is recorded relative to it' \
    grep -qx 'binary: ~/bin/hometool' "$HOMETOOL_META"
expect_pass "capture: ... and so is the argv naming that same binary" \
    grep -qE '^  - ~/bin/hometool ' "$HOMETOOL_META"
expect_fail "capture: ... so no absolute home path reaches the file at all" \
    grep -q -- "$DHOME/bin" "$HOMETOOL_META"

# The control: with $HOME elsewhere the same binary stays absolute, so the
# rewrite is $HOME-driven rather than applied to every path.
HOME="$DHOME/elsewhere" reg_q "$DHOME" tool capture hometool -f
expect_pass 'capture: ... while a binary outside $HOME keeps its absolute path' \
    grep -qx "binary: $DHOME/bin/hometool" "$HOMETOOL_META"

# Back to this section's sandbox: the blocks below capture $DFIX's binaries.
use_sandbox_path "$DFIX"

# ADR-0117: a directory with no meta is an unfinished capture, not a finished one.
reg_q "$DFIX" tool capture wtool
rm -f "$DFIX/docs/help/wtool/7.0.0/meta"
reg_q "$DFIX" tool capture wtool
expect_pass "capture: a directory with no meta is NOT a finished capture" \
    test -f "$DFIX/docs/help/wtool/7.0.0/meta"

# A capture write failing part-way removes what it wrote. Driven from Python
# because the failure must land BETWEEN two writes; the seam is
# atomic.atomic_write_text, the one writer every file in reg goes through.
python3 -B -c '
import os, shutil, sys
sys.path.insert(0, sys.argv[1])
from reglib import atomic, tools

root, name = sys.argv[2], "wtool"
spec = tools.ToolSpec(name, "any", "--version", ("cache",))
out = tools.capture_dir(root, name, "7.0.0")
shutil.rmtree(out, ignore_errors=True)

real_write, state = atomic.atomic_write_text, {"n": 0}
def fake_write(path, text, **k):
    if os.sep + "docs" + os.sep + "help" + os.sep in path:
        state["n"] += 1
        if state["n"] == 2:
            raise OSError(28, "No space left on device")
    return real_write(path, text, **k)

atomic.atomic_write_text = fake_write
try:
    version, written, cause = tools.capture(root, spec)
finally:
    atomic.atomic_write_text = real_write
print("cause=" + cause)
print("written=" + ",".join(written))
print("ondisk=" + ("GONE" if not os.path.exists(out) else ",".join(sorted(os.listdir(out)))))
version, written, cause = tools.capture(root, spec)
print("rerun=" + (cause or "ok"))
' "$LIB" "$DFIX" > "$DFIX/wfail.txt" 2>&1

expect_pass "capture: a write failing part-way reports write-failed" \
    grep -q '^cause=write-failed' "$DFIX/wfail.txt"
expect_pass "capture: ... names nothing as written, because nothing survives" \
    grep -q '^written=$' "$DFIX/wfail.txt"
expect_pass "capture: ... and removes the partial directory it had started" \
    grep -q '^ondisk=GONE' "$DFIX/wfail.txt"
expect_pass "capture: ... so the next run recaptures instead of skipping forever" \
    grep -q '^rerun=ok' "$DFIX/wfail.txt"

# --force replaces the version: a subcommand dropped from the declaration
# must not leave a .txt the meta no longer names.
printf 'prunetool\tany\t--version\tcache,remote\n' >> "$DFIX/.reg/tools"
reg_q "$DFIX" tool capture prunetool
expect_pass "capture: both declared subcommands are captured first" \
    test -f "$DFIX/docs/help/prunetool/4.0.0/remote.txt"
grep -v '^prunetool' "$DFIX/.reg/tools" > "$DFIX/tools.trimmed"
cp "$DFIX/tools.trimmed" "$DFIX/.reg/tools"
printf 'prunetool\tany\t--version\tcache\n' >> "$DFIX/.reg/tools"
reg_q "$DFIX" tool capture prunetool --force
expect_fail "capture: --force removes a file the declaration no longer names" \
    test -f "$DFIX/docs/help/prunetool/4.0.0/remote.txt"
expect_pass "capture: --force keeps the files it still names" \
    test -f "$DFIX/docs/help/prunetool/4.0.0/cache.txt"
expect_pass "capture: --force leaves a complete capture, meta and all" \
    test -f "$DFIX/docs/help/prunetool/4.0.0/meta"

# Two declarations cannot claim one filename: `--sub root` slugs onto root.txt.
printf 'colltool\tany\t--version\troot\n' >> "$DFIX/.reg/tools"
stderr_to "$DFIX/coll.txt" "$DFIX" tool capture colltool
expect_fail "capture: a subcommand colliding with root.txt is refused" \
    reg_q "$DFIX" tool capture colltool
expect_pass "capture: ... and the refusal names the file both sides claimed" \
    grep -q 'filename-collision:root.txt' "$DFIX/coll.txt"
expect_pass "capture: ... and names both sides, since the fix is to rename one" \
    grep -q "the tool itself.* and 'root'" "$DFIX/coll.txt"
expect_fail "capture: ... and nothing was written" \
    test -d "$DFIX/docs/help/colltool/1.1.1"

printf 'colltool2\tany\t--version\tcache delete,cache-delete\n' >> "$DFIX/.reg/tools"
cp "$DFIX/bin/colltool" "$DFIX/bin/colltool2"
chmod +x "$DFIX/bin/colltool2"
stderr_to "$DFIX/coll2.txt" "$DFIX" tool capture colltool2
expect_pass "capture: two subcommands slugging to one filename are refused too" \
    grep -q 'filename-collision:cache-delete.txt' "$DFIX/coll2.txt"

# The name is a path component too, and capture() removes a directory it
# computed from it.
expect_pass "capture: a name that could escape docs/help is refused by the library" \
    python3 -B -c '
import os, sys
sys.path.insert(0, sys.argv[1])
from reglib import tools
root = sys.argv[2]
version, written, cause = tools.capture(root, tools.ToolSpec("../../evil"))
if not cause.startswith("unsafe-name"):
    print("expected unsafe-name, got %r" % (cause,)); sys.exit(1)
if written:
    print("wrote %r" % (written,)); sys.exit(1)
sys.exit(0)
' "$LIB" "$DFIX"

printf '\n=== policy is inert: pin is gone, and a manifest naming it still works ===\n'
PREPO="$(new_repo)"
printf 'jq\tpin\t-\t-\t-\t-\told manifest\ncurl\tunversioned\t-\t-\t-\t-\tno version\n' > "$PREPO/.reg/tools"
expect_pass "a manifest naming pin or unversioned passes lint" \
    bash -c 'cd "$1" && python3 -B "$2" lint >/dev/null 2>&1' _ "$PREPO" "$REG"
expect_fail "lint no longer knows capture-missing" \
    bash -c 'cd "$1" && python3 -B "$2" lint 2>&1 | grep -q capture-missing' _ "$PREPO" "$REG"
expect_pass "tool check is gone: argparse refuses it with exit 2" \
    bash -c 'cd "$1" && python3 -B "$2" tool check >/dev/null 2>&1; test $? -eq 2' _ "$PREPO" "$REG"
PBEFORE="$(cat "$PREPO/.reg/tools")"
(cd "$PREPO" && python3 -B "$REG_CLI" tool add wget --policy pin >/dev/null 2>"$SANDBOX_ROOT/policy.err"); PRC=$?
expect_pass "tool add --policy is refused, and nothing is written" \
    bash -c 'test "$1" -ne 0 && test "$2" = "$(cat "$3")"' _ "$PRC" "$PBEFORE" "$PREPO/.reg/tools"
expect_eq "tool add --policy: ... with argparse's usage exit status" \
    "2" "$PRC"
expect_pass "tool add --policy: ... and stderr names the flag" \
    grep -q -- '--policy' "$SANDBOX_ROOT/policy.err"
expect_pass "tool add leaves an untouched tool's column 2 as written" \
    bash -c 'cd "$1" && python3 -B "$2" tool add wget >/dev/null && grep -qP "^jq\tpin\t" .reg/tools && grep -qP "^curl\tunversioned\t" .reg/tools' _ "$PREPO" "$REG"
expect_pass "doctor says a pin value has no effect" \
    bash -c 'cd "$1" && python3 -B "$2" doctor 2>&1 | grep -q "no longer has any effect"' _ "$PREPO" "$REG"
expect_fail "tool list prints no policy column" \
    bash -c 'cd "$1" && python3 -B "$2" tool list | grep -qE "\b(any|pin|unversioned)\b"' _ "$PREPO" "$REG"

# ADR-0456: a malformed manifest line is still a lint parse-error.
DK4="$(new_repo)"
printf 'garbage with spaces not tabs\n' >> "$DK4/.reg/tools"
expect_fail "lint: a malformed manifest line blocks as a parse-error" \
    reg_q "$DK4" lint
reg "$DK4" lint > "$DK4/lint.txt" 2>&1
expect_pass "lint: ... and it is reported against .reg/tools" \
    grep -q 'parse-error.*\.reg/tools' "$DK4/lint.txt"
DK5="$(new_repo)"
expect_pass "lint: a repo that declares no tools is clean" \
    reg_q "$DK5" lint
stderr_to "$DK5/quiet.err" "$DK5" lint
expect_eq "lint: stderr is EMPTY when there is nothing to say" \
    "" "$(cat "$DK5/quiet.err")"

test_summary
