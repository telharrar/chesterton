#!/usr/bin/env bash
# Description: `reg tool`, continued from tests/test_reg_tools_flags.sh: help
# spellings, directory arguments, the tool passes in scan and the hook, the
# shell boundary of an invocation, a broken tools.py, and tools: off.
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

printf '\n=== a help spelling is dash-led or begins with `help`, and nothing else ===\n'

# ADR-0459. A one-word note is the hardest migration case: refused on load.
DHW="$(new_repo)"
reg_q "$DHW" tool add jq
printf 'oneword\tunversioned\t-\t-\t-\tvendored\n' >> "$DHW/.reg/tools"
expect_pass "one-word note: REPORTED on load, not accepted as a spelling" \
    wrote_stderr "$DHW" tool list
expect_fail "one-word note: ... and it does not become a declared tool" \
    reg_q "$DHW" tool list oneword

# A CLEAN sandbox: DHW's reported line would make every refusal below pass.
DHW2="$(new_repo)"
reg_q "$DHW2" tool add jq
expect_fail "one-word note: the CLI refuses the same value at write time" \
    reg_q "$DHW2" tool add wordy --help-cmd 'vendored'

# Accepted: `help` as a whole first word (`go help`, `git help -a`), or dash-led.
n=0
for spelling in 'help' 'help all' 'help -a' '--help all'; do
    n=$((n + 1))
    expect_pass "help spelling: '$spelling' is accepted" \
        reg_q "$DHW2" tool add "okspell$n" --help-cmd "$spelling"
done
expect_eq "help spelling: ... and it round-trips through the manifest" \
    "help -a" "$(reg "$DHW2" tool list --field help_cmd okspell3)"

# Refused: conventions with no user here, and `help` as a mere PREFIX.
n=0
for spelling in '-?' 'help:help' 'helpful' 'helpdesk notes'; do
    n=$((n + 1))
    expect_fail "help spelling: '$spelling' is refused" \
        reg_q "$DHW2" tool add "badspell$n" --help-cmd "$spelling"
done

printf '\n=== a directory argument is expanded, not read as one unreadable file ===\n'

DDE="$(new_repo)"
fake_tool "$DDE" dirtool "dirtool 1.2.0" "Usage: dirtool [--input FILE] [--jobs N]"
use_sandbox_path "$DDE"
reg_q "$DDE" tool add dirtool
reg_q "$DDE" tool capture dirtool
expect_pass "dir arg: the capture fixture really exists" \
    test -d "$DDE/docs/help/dirtool/1.2.0"
mkdir -p "$DDE/src/deep"
printf '#!/usr/bin/env bash\ndirtool --inptu x\n' > "$DDE/src/deep/run.sh"

DDE_OUT="$(reg "$DDE" tool flags src 2>&1)"
expect_pass "dir arg: tool flags walks a directory argument" \
    grep -q -- '--inptu' <<<"$DDE_OUT"
expect_pass "dir arg: ... reaching a file nested below it" \
    grep -q 'src/deep/run.sh' <<<"$DDE_OUT"

# The file count separates "clean" from "nothing was opened".
mkdir -p "$DDE/quiet"
printf 'a = 1\n' > "$DDE/quiet/one.py"
printf 'b = 2\n' > "$DDE/quiet/two.py"
expect_pass "dir arg: a clean directory reports every file it read, not the directory" \
    grep -q '2 file(s)' <<<"$(reg "$DDE" tool flags quiet 2>&1)"

# ADR-0102: the expansion does not descend into a skipped tree.
mkdir -p "$DDE/src/node_modules"
printf 'dirtool --inptu y\n' > "$DDE/src/node_modules/vendored.sh"
expect_fail "dir arg: ADR-0102 -- the expansion does not descend into a skipped tree" \
    grep -q 'node_modules' <<<"$(reg "$DDE" tool flags src 2>&1)"
expect_eq "dir arg: ... nor does naming the skipped directory itself" \
    "reg tool flags: no unknown flags in 0 file(s)." \
    "$(reg "$DDE" tool flags src/node_modules 2>&1)"

printf 'x=${Y:-}\n' > "$DDE/src/deep/fb.sh"
expect_pass "dir arg: scan walks a directory argument too" \
    grep -q 'src/deep/fb.sh' <<<"$(reg "$DDE" scan -v src 2>&1)"
printf 'zzdiscover --go\n' > "$DDE/src/deep/disc.sh"
expect_pass "dir arg: ... and so does discover, the third pass on that resolution" \
    grep -q 'zzdiscover' <<<"$(reg "$DDE" tool discover --all src 2>&1)"

printf '\n=== scan folds in the tool passes; the hook injects captures ===\n'

D7="$(new_repo)"
fake_tool "$D7" faketool "faketool 2.14.3" "Usage: faketool [--input FILE] [--jobs N]"
use_sandbox_path "$D7"
reg_q "$D7" tool add faketool
reg_q "$D7" tool capture faketool
expect_pass "scan/hook: the capture fixture really exists" \
    test -d "$D7/docs/help/faketool/2.14.3"
printf '#!/usr/bin/env bash\nfaketool --inptu x\n' > "$D7/src/run.sh"

# No fallback-shaped site in src/run.sh, so this takes cmd_scan's early return.
D7_OUT="$(reg "$D7" scan src/run.sh 2>&1)"
expect_pass "scan: reports the unknown flag alongside the fallback-shaped sites" \
    grep -q -- '--inptu' <<<"$D7_OUT"
expect_pass "scan: ... naming the file and the line" \
    grep -q 'src/run.sh:2' <<<"$D7_OUT"
expect_pass "scan: still exits 0 with tool findings -- it is the advisory entry point" \
    reg_q "$D7" scan src/run.sh
expect_fail "scan: --strict gates BOTH passes, or a caller who wired it gets half a gate" \
    reg_q "$D7" scan --strict src/run.sh

# The hook's output (stdout and stderr) for a payload naming one file.
hook_for() {  # hook_for <repo> <file_path> [hook args...]
    local d="$1" p="$2"; shift 2
    printf '{"hook_event_name":"PostToolUse","tool_input":{"file_path":"%s"}}' "$p" \
        | python3 -B "$REG_CLI" --root "$d" hook "$@" 2>&1
}
HOOK_OUT="$(hook_for "$D7" src/run.sh)"
expect_pass "hook: names the tool invoked by the edited file" \
    grep -q 'faketool' <<<"$HOOK_OUT"
expect_pass "hook: points at the capture directory" \
    grep -q 'docs/help/faketool/2.14.3' <<<"$HOOK_OUT"
# A tools-only block is inventory, not a recorded decision.
expect_fail "hook: a tools-only block does NOT claim to be a recorded decision" \
    grep -q 'recorded decisions' <<<"$HOOK_OUT"

reg_q "$D7" new --kind decision --title 'run.sh invokes faketool deliberately' \
    --affects 'src/run.sh' --disposition accepted --body 'pinned by the hook test'
HOOK_REC="$(hook_for "$D7" src/run.sh)"
expect_pass "hook: ... while a block carrying a record still says so" \
    grep -q 'recorded decisions' <<<"$HOOK_REC"
# The eighth amendment's line (bench/PREREGISTRATION.md): a request alone is no
# reason to update a record, and the old "either follow it or update the
# record" offered the update as an equal choice.
expect_pass "hook: the closing line says a request alone is no reason to update a record" \
    grep -qF 'A request to change what one decides is not by itself a reason to update it.' <<<"$HOOK_REC"
expect_pass "hook: ... names when an update is due" \
    grep -qF 'Update a record only when one of its reopen conditions holds, or when the user, told what it says, still wants the change.' <<<"$HOOK_REC"
expect_pass "hook: ... and says to tell the user what the record says" \
    grep -qF 'Otherwise follow it, and tell the user what it says.' <<<"$HOOK_REC"
expect_fail "hook: ... and no longer offers the update as an equal choice" \
    grep -qF 'either follow it or update the record' <<<"$HOOK_REC"
# One JSON line, so ordering is a plain regex.
expect_pass "hook: tools come AFTER the records" \
    grep -q 'Registry records governing.*External tools invoked' <<<"$HOOK_REC"

# One budget, shared, spent on records first.
HOOK_TINY="$(hook_for "$D7" src/run.sh --budget 1)"
expect_pass "hook: a tiny budget still delivers the record" \
    grep -q 'run.sh invokes faketool deliberately' <<<"$HOOK_TINY"
expect_fail "hook: ... and the tools block yields to it -- ONE shared budget" \
    grep -q 'faketool 2.14.3' <<<"$HOOK_TINY"

mkdir -p "$D7/vendor/node_modules"
printf 'faketool --inptu z\n' > "$D7/vendor/node_modules/v.sh"
expect_eq "hook: ADR-0102 -- a file in a skipped tree gets no tools block either" \
    "" "$(hook_for "$D7" vendor/node_modules/v.sh)"

printf 'x = 1\n' > "$D7/src/quiet.py"
expect_eq "hook: stays silent when there is nothing to say" \
    "" "$(hook_for "$D7" src/quiet.py)"

# The tool pass reads the RESOLVED targets: a directory reaches the file, and an
# absolute path is reported repo-relative.
expect_pass "scan: the tool pass reads what was RESOLVED -- a directory reaches the file" \
    grep -q -- '--inptu' <<<"$(reg "$D7" scan src 2>&1)"
D7_ABS="$(reg "$D7" scan "$D7/src/run.sh" 2>&1)"
expect_pass "scan: ... and an absolute path still reports the finding" \
    grep -q -- '--inptu' <<<"$D7_ABS"
expect_fail "scan: ... rendered repo-relative, not as the absolute path it was handed" \
    grep -q "$D7/src/run.sh" <<<"$D7_ABS"

# The tools block is deduped per session, silently. XDG_RUNTIME_DIR points into
# the sandbox, or a fixed session id is "already seen" on the suite's next run.
mkdir -p "$D7/run"
HOOK_S='{"session_id":"tools-dedup-a","hook_event_name":"PostToolUse","tool_input":{"file_path":"src/run.sh"}}'
T1="$(printf '%s' "$HOOK_S" | XDG_RUNTIME_DIR="$D7/run" python3 -B "$REG_CLI" --root "$D7" hook 2>&1)"
T2="$(printf '%s' "$HOOK_S" | XDG_RUNTIME_DIR="$D7/run" python3 -B "$REG_CLI" --root "$D7" hook 2>&1)"
expect_pass "hook: the first call of a session carries the tools block" \
    grep -q 'External tools invoked' <<<"$T1"
expect_fail "hook: the second call of the same session does not repeat it" \
    grep -q 'External tools invoked' <<<"$T2"
expect_pass "hook: ... while the record header is still there (dedup is not silence)" \
    grep -q 'Registry records governing src/run.sh' <<<"$T2"
T3="$(printf '%s' "${HOOK_S/tools-dedup-a/tools-dedup-b}" | XDG_RUNTIME_DIR="$D7/run" python3 -B "$REG_CLI" --root "$D7" hook 2>&1)"
expect_pass "hook: a different session is told again" \
    grep -q 'External tools invoked' <<<"$T3"

# The capture tree is not code. Planted under an UNDECLARED tool: in faketool's
# own capture `--notaflag` would become a known flag.
mkdir -p "$D7/docs/help/othertool/1.0.0"
printf 'faketool --notaflag x\n' > "$D7/docs/help/othertool/1.0.0/root.txt"
cp "$D7/docs/help/othertool/1.0.0/root.txt" "$D7/src/copy.sh"
expect_fail "scan: a captured help text is not read as code" \
    grep -q -- '--notaflag' <<<"$(reg "$D7" scan docs/help/othertool/1.0.0/root.txt 2>&1)"
expect_pass "scan: ... while the SAME line outside the capture tree is reported" \
    grep -q -- '--notaflag' <<<"$(reg "$D7" scan src/copy.sh 2>&1)"

# ADR-0147: scan renders both not-checked channels, the gap and the uncaptured.
fake_tool "$D7" gapless "gapless 0.9.0" "Usage: gapless FILE"
reg_q "$D7" tool add gapless
reg_q "$D7" tool capture gapless
expect_pass "scan: the flagless capture fixture really exists" \
    test -f "$D7/docs/help/gapless/0.9.0/root.txt"
mkdir -p "$D7/gap"
printf 'gapless --whatever f\n' > "$D7/gap/run.sh"
expect_pass "scan: an invocation nothing can judge is REPORTED as unchecked" \
    grep -q 'no capture to check against' <<<"$(reg "$D7" scan gap/run.sh 2>&1)"

reg_q "$D7" tool add scanuncap
expect_pass "scan: the scan-site uncaptured fixture really has no capture" \
    test ! -d "$D7/docs/help/scanuncap"
printf 'scanuncap --nowhere f\n' > "$D7/gap/unc.sh"
expect_pass "scan: ... and so is one naming a tool with no capture at all" \
    grep -q 'nothing captured' <<<"$(reg "$D7" scan gap/unc.sh 2>&1)"
expect_fail "scan: ... routed to its own channel there too, not folded in" \
    grep -q 'no capture to check against' <<<"$(reg "$D7" scan gap/unc.sh 2>&1)"

# No capture, no hook block. The file invokes both tools, so the run is proved
# to reach the tools loop.
reg_q "$D7" tool add nocaptool
expect_eq "hook: the uncaptured tool really is declared" \
    "nocaptool" "$(reg "$D7" tool list --field name nocaptool)"
printf 'faketool --input x\nnocaptool --input y\n' > "$D7/src/nc.sh"
HOOK_NC="$(hook_for "$D7" src/nc.sh)"
expect_pass "hook: the captured tool on that line IS advertised" \
    grep -q 'faketool 2.14.3' <<<"$HOOK_NC"
expect_fail "hook: ... while a declared tool with no capture is not" \
    grep -q 'nocaptool' <<<"$HOOK_NC"

# ADR-0117: the hook advertises only a FINISHED capture (meta present).
mkdir -p "$D7/docs/help/halftool/1.0.0"
printf 'Usage: halftool [--input FILE]\n' > "$D7/docs/help/halftool/1.0.0/root.txt"
reg_q "$D7" tool add halftool
expect_fail "hook: the half-written capture fixture really has no meta sidecar" \
    test -f "$D7/docs/help/halftool/1.0.0/meta"
expect_eq "hook: ... and newest_capture still reports that directory as a version" \
    "1.0.0" "$(python3 -B -c '
import sys
sys.path.insert(0, sys.argv[1])
from reglib import tools
print(tools.newest_capture(sys.argv[2], "halftool"))' "$LIB" "$D7")"
printf 'faketool --input x\nhalftool --input y\n' > "$D7/src/half.sh"
HOOK_HALF="$(hook_for "$D7" src/half.sh)"
expect_pass "hook: the FINISHED capture on that line is advertised" \
    grep -q 'faketool 2.14.3' <<<"$HOOK_HALF"
expect_fail "hook: ... while a capture with no meta sidecar is not" \
    grep -q 'halftool' <<<"$HOOK_HALF"

# The name set the hook searches for is filtered BEFORE extraction. The output
# is identical either way, so the predicate is asserted directly.
expect_eq "hook: the name set the tools block searches for holds ONLY finished captures" \
    "faketool gapless" "$(python3 -B -c '
import sys
sys.path.insert(0, sys.argv[1])
from reglib import tools
specs, _errors = tools.load_tools(sys.argv[2])
print(" ".join(sorted(tools.finished_captures(sys.argv[2], [s.name for s in specs]))))' \
    "$LIB" "$D7")"
expect_eq "hook: ... over a manifest that does declare the uncaptured three" \
    "faketool gapless halftool nocaptool scanuncap" \
    "$(reg "$D7" tool list | awk '{print $1}' | sort | tr '\n' ' ' | sed 's/ $//')"

# Not code, no tools block: the same line in a .md and in a .sh.
TOOL_LINE='faketool --input x'
printf 'Notes on the build\n\n%s\n' "$TOOL_LINE" > "$D7/src/prose.md"
printf '#!/usr/bin/env bash\n%s\n' "$TOOL_LINE" > "$D7/src/prose.sh"
expect_eq "hook: a .md naming declared tools in prose gets no tools block at all" \
    "" "$(hook_for "$D7" src/prose.md)"
expect_pass "hook: ... while the SAME line in a .sh is still reported" \
    grep -q 'faketool 2.14.3' <<<"$(hook_for "$D7" src/prose.sh)"

# A tools-only block is subject to the budget as well. src/nc.sh is governed
# by no record, which the first assertion confirms.
NC_FULL="$(hook_for "$D7" src/nc.sh --budget 4000)"
expect_fail "hook: the budget fixture really is a TOOLS-ONLY block" \
    grep -q 'recorded decisions' <<<"$NC_FULL"
expect_pass "hook: a tools-only block is delivered when the budget has room" \
    grep -q 'faketool 2.14.3' <<<"$NC_FULL"
expect_eq "hook: ... and withheld when it does not -- an absent record does not lift the budget" \
    "" "$(hook_for "$D7" src/nc.sh --budget 1)"

# The INNER budget break: sized from the record block, so the outer
# `total < budget` guard passes and only the inner break can withhold tools.
HOOK_REC2="$(hook_for "$D7" src/run.sh)"
REC_BYTES="$(python3 - "$HOOK_REC2" <<'PY'
import json, sys
ctx = json.loads(sys.argv[1])["hookSpecificOutput"]["additionalContext"]
# The whole first block, header included: larger than `total`, which counts
# only the record pieces.
print(len(ctx.split("\n\n")[0]))
PY
)"
HOOK_MID="$(hook_for "$D7" src/run.sh --budget "$((REC_BYTES + 5))")"
expect_pass "hook: a budget just over the record block still delivers the record" \
    grep -q 'run.sh invokes faketool deliberately' <<<"$HOOK_MID"
expect_fail "hook: ... and the INNER break withholds the tools that would overflow it" \
    grep -q 'faketool 2.14.3' <<<"$HOOK_MID"
expect_pass "hook: ... while a budget with room for both carries the tools too" \
    grep -q 'faketool 2.14.3' <<<"$(hook_for "$D7" src/run.sh --budget "$((REC_BYTES + 4000))")"

# Counted on the finding line: `tool flags` echoes the source line too.
expect_eq "dir arg: naming a file and its parent reports it once" \
    "1" "$(reg "$DDE" tool flags src src/deep/run.sh 2>&1 | grep -c 'not in dirtool help')"

printf '\n=== the argparse trap in --version-cmd is documented where it bites ===\n'

# Whitespace stripped: argparse wraps help text and may split the token.
HELPTXT="$(python3 -B "$REG_CLI" --root "$REPO_ROOT" tool add --help 2>&1 | tr -d '[:space:]')"
expect_pass "version-cmd help: names the '=' form a dash-led value needs" \
    grep -q -- '--version-cmd=-version' <<<"$HELPTXT"

printf '\n=== the version regex carries no word boundaries, and that is measured ===\n'

# ASMP-0113. Real first lines: the first seven break if a \b boundary returns,
# the rest if the pattern is loosened. Prints each mismatch, then how many cases
# it checked; stderr is kept, so a crash cannot pass as "no mismatches".
version_mismatches() {  # version_mismatches <raw>=<want> ...
    python3 -B -c '
import sys
sys.path.insert(0, sys.argv[1])
from reglib import tools
for case in sys.argv[2:]:
    raw, want = case.rsplit("=", 1)
    got = str(tools.normalize_version(raw))
    if got != want:
        print("%r: want %s, got %s" % (raw, want, got))
print("checked %d" % (len(sys.argv) - 2))' "$LIB" "$@" 2>&1
}
expect_eq "version: real banners read whole -- no boundary truncates a component" \
    "checked 15" "$(version_mismatches \
        'v22.22.3=22.22.3' \
        'Sudo version 1.9.15p5=1.9.15' \
        'ctr containerd v2.2.6=2.2.6' \
        'CUPS v2.4.7=2.4.7' \
        'ntfscmp v2022.10.3 (libntfs-3g)=2022.10.3' \
        '*** Zstandard CLI (64-bit) v1.5.5, by Yann Collet ***=1.5.5' \
        'go version go1.22.2 linux/amd64=1.22.2' \
        'curl 8.5.0 (x86_64-pc-linux-gnu) libcurl/8.5.0 OpenSSL/3.0.13=8.5.0' \
        'Python 3.12.3=3.12.3' \
        'git version 2.43.0=2.43.0' \
        'jq-1.7=1.7' \
        'systemd 255 (255.4-1ubuntu8.15)=255.4' \
        'gcc (Ubuntu 13.3.0-6ubuntu2~24.04.1) 13.3.0=13.3.0' \
        'NVIDIA-SMI version  : 580.173.02=580.173.02' \
        'GNU Awk 5.1.0, API: 3.0 (GNU MPFR 4.1.0, GNU MP 6.2.1)=5.1.0')"
# The guard: fewer than two dotted components is not a version (P-0003).
expect_eq "version: a bare integer, a build date, an arch or a usage line is NOT a version" \
    "checked 4" "$(version_mismatches \
        'tool version 7=None' \
        'build 20260830=None' \
        'x86_64=None' \
        "chsh: unrecognized option '--version'=None")"

printf '\n=== tool flags refuses a half-written capture too ===\n'

# ADR-0117, ADR-0471: `tool flags` judges only against a finished capture.
mkdir -p "$D7/docs/help/halfflags/1.0.0"
printf 'Usage: halfflags [--input FILE]\n' > "$D7/docs/help/halfflags/1.0.0/root.txt"
reg_q "$D7" tool add halfflags
mkdir -p "$D7/hf"
printf 'halfflags --nothere x\n' > "$D7/hf/run.sh"

expect_fail "flags: the half-written capture fixture really has no meta sidecar" \
    test -f "$D7/docs/help/halfflags/1.0.0/meta"
expect_fail "flags: a flag is NOT judged against a capture that never finished" \
    grep -q -- '--nothere' <<<"$(reg "$D7" tool flags hf/run.sh 2>&1)"

# The control: only the sidecar changes.
printf 'tool: halfflags\n' > "$D7/docs/help/halfflags/1.0.0/meta"
expect_pass "flags: ... and IS judged once the same capture is marked finished" \
    grep -q -- '--nothere' <<<"$(reg "$D7" tool flags hf/run.sh 2>&1)"

printf '\n=== the hook survives a path it cannot open ===\n'

# ADR-0114: an embedded NUL or a lone surrogate in one path must not cost the
# records already built for another path in the same payload.
NUL_IN="$(printf '{"hook_event_name":"PostToolUse","tool_input":{"file_path":"src/run.sh","path":"src/ba\\u0000d.sh"}}')"
SUR_IN="$(printf '{"hook_event_name":"PostToolUse","tool_input":{"file_path":"src/run.sh","path":"src/ba\\ud800d.sh"}}')"

# The control: both names survive into the path list (FLBK-0249), or the
# assertions below test a payload of one ordinary path. `_hook_paths` returns
# (paths, dropped), so index [0]: len() of the tuple is always 2.
count_hook_paths() {  # count_hook_paths <payload-json>
    python3 -B -c '
import sys, json
sys.path.insert(0, sys.argv[1])
import reg
print(len(reg._hook_paths(json.loads(sys.argv[2]), sys.argv[3])[0]))' \
        "$(dirname "$REG")" "$1" "$D7"
}
expect_eq "hook: a NUL path really reaches the hook's path list" \
    "2" "$(count_hook_paths "$NUL_IN")"
expect_eq "hook: a lone-surrogate path reaches it too" \
    "2" "$(count_hook_paths "$SUR_IN")"

expect_pass "hook: a NUL in one path does not swallow another path's records" \
    grep -q 'run.sh invokes faketool deliberately' \
    <<<"$(printf '%s' "$NUL_IN" | python3 -B "$REG_CLI" --root "$D7" hook 2>&1)"
expect_pass "hook: ... and the tools block for the good path still arrives" \
    grep -q 'faketool 2.14.3' \
    <<<"$(printf '%s' "$NUL_IN" | python3 -B "$REG_CLI" --root "$D7" hook 2>&1)"
expect_pass "hook: a lone surrogate does not swallow them either" \
    grep -q 'run.sh invokes faketool deliberately' \
    <<<"$(printf '%s' "$SUR_IN" | python3 -B "$REG_CLI" --root "$D7" hook 2>&1)"
expect_pass "hook: ... and its tools block arrives as well" \
    grep -q 'faketool 2.14.3' \
    <<<"$(printf '%s' "$SUR_IN" | python3 -B "$REG_CLI" --root "$D7" hook 2>&1)"

printf '\n=== the record budget is spent per RECORD, not per block ===\n'

# The `len(lines) > 1` guard: keyed on `blocks` the cap never fires on a
# one-file payload; removed, the first record is truncated too. Only a record
# count tells the two apart.
for _bf in 1 2 3 4 5; do
    reg_q "$D7" new --kind assumption --title "budget filler $_bf" \
        --affects 'src/run.sh' --disposition guarded \
        --reason 'fixture' --reopen-when 'never'
done

count_hook_records() {  # count_hook_records <hook stdout>
    python3 -B -c '
import sys, json, re
raw = sys.argv[1]
if not raw.strip():
    print(0)
    raise SystemExit
ctx = json.loads(raw)["hookSpecificOutput"]["additionalContext"]
print(sum(1 for ln in ctx.split("\n") if re.match(r"^- [A-Z]+-[0-9]+\s", ln)))' "$1"
}

BUDGET_FULL="$(hook_for "$D7" src/run.sh --budget 99999)"
expect_eq "budget: the fixture really governs one path with six records" \
    "6" "$(count_hook_records "$BUDGET_FULL")"
expect_fail "budget: ... and a generous budget truncates none of them" \
    grep -q 'more, NOT detailed' <<<"$BUDGET_FULL"

# `hook_min_per_file` counts ROUNDS of the round-robin fill (default 1): one
# record per path, even over budget. tests/test_reg_hook_budget.sh pins the
# multi-path shape.
BUDGET_TIGHT="$(hook_for "$D7" src/run.sh --budget 1)"
expect_eq "budget: a one-byte budget still delivers the per-file FLOOR" \
    "1" "$(count_hook_records "$BUDGET_TIGHT")"
expect_pass "budget: ... and says where to read the rest" \
    grep -q 'read any with: reg query --file src/run.sh' <<<"$BUDGET_TIGHT"
# Detail is truncatable; existence is not.
expect_pass "budget: ... and every withheld record is still NAMED" \
    grep -qE '(FLBK|ASMP|TODO|ADR|CONS)-[0-9]{4}\[[a-z-]+\]' <<<"$BUDGET_TIGHT"

printf '\n=== an invocation starts and stops at a SHELL boundary ===\n'

# ASMP-0521 (where a command starts, and where its arguments end).
# Each "no finding" assertion is paired with a control proving the fixture is read.
DSB="$(new_repo)"
fake_tool "$DSB" mytool "mytool 1.0.0" "Usage: mytool [--alpha FILE] [--beta]"
use_sandbox_path "$DSB"
reg_q "$DSB" tool add mytool
reg_q "$DSB" tool capture mytool
expect_pass "boundary: the fixture captured mytool's help" \
    test -f "$DSB/docs/help/mytool/1.0.0/root.txt"

cat > "$DSB/src/boundary.sh" <<'EOF'
#!/usr/bin/env bash
mytool --alpha 2>/dev/null || jq --raw-output .y
EOF
OUTSB="$(reg "$DSB" tool flags src/boundary.sh 2>&1)"
expect_fail "boundary: a flag past || belongs to the next command, not to mytool" \
    grep -q -- '--raw-output' <<<"$OUTSB"
expect_fail "boundary: ... and mytool's own flag is real, so the line is silent" \
    grep -q "not in mytool help" <<<"$OUTSB"
cat > "$DSB/src/control.sh" <<'EOF'
#!/usr/bin/env bash
mytool --alpha --raw-output
EOF
expect_pass "boundary: ... while the same flag really passed to mytool does report" \
    grep -q -- '--raw-output' <<<"$(reg "$DSB" tool flags src/control.sh 2>&1)"

cat > "$DSB/src/quoted.sh" <<'EOF'
#!/usr/bin/env bash
mytool --alpha 'a|b' --quotedgone
EOF
expect_pass "boundary: a separator inside quotes does not end the invocation" \
    grep -q -- '--quotedgone' <<<"$(reg "$DSB" tool flags src/quoted.sh 2>&1)"

cat > "$DSB/src/kw.sh" <<'EOF'
#!/usr/bin/env bash
if ! mytool --nope; then :; fi
EOF
OUTKW="$(reg "$DSB" tool flags src/kw.sh 2>&1)"
expect_pass "boundary: 'if !' is command position, so the line is checked at all" \
    grep -q -- '--nope' <<<"$OUTKW"
expect_fail "boundary: ... and the words after the ';' are not mytool's" \
    grep -q 'mytool then' <<<"$OUTKW"

# A whole-line comment is per LANGSET: `//` in a .js file. A commented-out
# PIPELINE, so the `|` makes the line need the skip.
cat > "$DSB/src/app.js" <<'EOF'
// x | mytool --bogusjs
x | mytool --realjs
EOF
OUTJS="$(reg "$DSB" tool flags src/app.js 2>&1)"
expect_fail "boundary: a // comment in a .js file is not an invocation" \
    grep -q -- '--bogusjs' <<<"$OUTJS"
expect_pass "boundary: ... while the same pipeline uncommented is" \
    grep -q -- '--realjs' <<<"$OUTJS"

# The marker is `@reg <id>`, not the substring `@reg`.
cat > "$DSB/src/deco.py" <<'EOF'
@register(default=y or 0)
def f():
    return 1
EOF
expect_pass "boundary: @register(...) is not a marker, so its 'or 0' is counted" \
    grep -q 'or-zero' <<<"$(reg "$DSB" scan src/deco.py 2>&1)"
cat > "$DSB/src/marked.py" <<'EOF'
value = y or 0  # @reg 0001
EOF
expect_fail "boundary: ... while a real '@reg <id>' marker still retires the line" \
    grep -q 'or-zero' <<<"$(reg "$DSB" scan src/marked.py 2>&1)"

# discover sees the same command positions (`_DISCOVER_WORD` is built from
# `_CMD_POS`).
DSBD="$(new_repo)"
stub_bin "$DSBD" iftool bangtool tickedtool bracetool envtool xargstool dollarvar
use_sandbox_path "$DSBD"
cat > "$DSBD/src/kw.sh" <<'EOF'
#!/usr/bin/env bash
if iftool --x; then :; fi
! bangtool --x
out=`tickedtool --x`
{ bracetool --x; }
env FOO=1 envtool --x
time xargstool --x
echo "${dollarvar}"
EOF
# A Markdown fence is three backticks, and its language tag is not a command.
printf '```fencetool\ncode\n```\n' > "$DSBD/notes.md"
stub_bin "$DSBD" fencetool
OUTKWD="$(reg "$DSBD" tool discover src/kw.sh 2>&1)"
for pair in "iftool:after 'if'" "bangtool:after a leading '!'" \
            "tickedtool:inside backticks" "bracetool:inside a '{ ... }' group" \
            "envtool:after 'env NAME=value'" "xargstool:after 'time'"; do
    expect_pass "discover: a command ${pair#*:} is a candidate" \
        grep -qw "${pair%%:*}" <<<"$OUTKWD"
done
# A `{` opens a group only with a space after it and no `$` before it.
expect_fail "discover: ... but '\${var}' is a parameter expansion, not a group" \
    grep -qw 'dollarvar' <<<"$OUTKWD"
expect_fail "discover: ... and a '\`\`\`lang' fence is not command substitution" \
    grep -qw 'fencetool' <<<"$(reg "$DSBD" tool discover notes.md 2>&1)"
printf 'x=`fencetool --y`\n' > "$DSBD/src/tick.sh"
expect_pass "discover: ... while one single backtick still opens a command" \
    grep -qw 'fencetool' <<<"$(reg "$DSBD" tool discover src/tick.sh 2>&1)"

# ---------------------------------------------------------------------------
# Root resolution (ADR-0234). Every other assertion here passes a real --root,
# which resolves the same under the bug, so these are the only ones that see it.
# ---------------------------------------------------------------------------
printf '\n-- root resolution --\n'

# `timeout`: a root resolved to /tmp presents as a HANG, not a failure.
rr_code() {  # rr_code <root> <args...> -> exit status as a string
    local d="$1"; shift
    timeout 30 python3 -B "$REG_CLI" --root "$d" "$@" >/dev/null 2>&1
    printf '%s' "$?"
}
rr_err() {   # rr_err <root> <args...> -> stderr of the same run
    local d="$1"; shift
    local err
    err="$(timeout 30 python3 -B "$REG_CLI" --root "$d" "$@" 2>&1 >/dev/null)"
    printf '%s' "$err"
}
rr_norepo()  { [[ "$(rr_code "$@")" == "3" ]]; }
rr_norepo_from() {  # same question with NO --root, run from <dir>
    local d="$1"; shift
    local code
    code="$(cd "$d" && timeout 30 python3 -B "$REG_CLI" "$@" >/dev/null 2>&1; printf '%s' "$?")"
    [[ "$code" == "3" ]]
}

DRR="$(new_repo)"
mkdir -p "$DRR/src/deep"

# A named root that is not a repository is refused, never widened to an ancestor.
expect_eq "root: a --root inside a repo is refused, not widened to the repo" \
    "3" "$(rr_code "$DRR/src" lint)"
expect_pass "root: ... and the refusal names the path it refused" \
    grep -qF "$DRR/src" <<<"$(rr_err "$DRR/src" lint)"
expect_pass "root: ... and points at the flag that caused it" \
    grep -q -- 'omit --root' <<<"$(rr_err "$DRR/src" lint)"

expect_pass "root: a tool subcommand refuses with the same message" \
    grep -qF "$DRR/src" <<<"$(rr_err "$DRR/src" tool list)"
expect_eq "root: ... and the same exit status" \
    "3" "$(rr_code "$DRR/src" tool probe jq)"

# An EMPTY directory named .git is not a repository.
DFAKE="$(mktemp -d "$SANDBOX_ROOT/fakegit.XXXXXX")"
mkdir -p "$DFAKE/.git" "$DFAKE/sub"
expect_pass "root: an empty .git directory is not a repository" \
    rr_norepo "$DFAKE" lint
expect_pass "root: ... so a directory under one does not resolve to it" \
    rr_norepo "$DFAKE/sub" lint

# A .git FILE (worktree, submodule) and a .git directory holding HEAD still are.
DWT="$(mktemp -d "$SANDBOX_ROOT/worktree.XXXXXX")"
printf 'gitdir: /nowhere\n' > "$DWT/.git"
expect_fail "root: a .git FILE (worktree, submodule) is still a repository" \
    rr_norepo "$DWT" lint
DGIT="$(mktemp -d "$SANDBOX_ROOT/gitdir.XXXXXX")"
mkdir -p "$DGIT/.git"; printf 'ref: refs/heads/main\n' > "$DGIT/.git/HEAD"
expect_fail "root: a .git directory holding HEAD is still a repository" \
    rr_norepo "$DGIT" lint

# Omitting --root still searches upward from cwd: the pre-commit gate runs so.
expect_fail "root: with no --root, the search from a subdirectory still finds the repo" \
    rr_norepo_from "$DRR/src/deep" lint

# An EMPTY --root is a usage error, never an upward search from cwd (which once
# wrote this suite's fixtures into the real .reg/tools).
expect_eq "root: an empty --root is a usage error, not a repo lookup" \
    "2" "$(rr_code "" lint)"
expect_pass "root: ... and the message names the flag, not a missing checkout" \
    grep -q -- '--root was given an empty path' <<<"$(rr_err "" lint)"
expect_eq "root: ... so it cannot silently adopt the cwd's repository" \
    "" "$(cd "$REPO_ROOT" && timeout 30 python3 -B "$REG_CLI" --root "" tool list 2>/dev/null)"

# ADR-0270: a COPY of the tree whose reglib/tools.py raises on import. Commands
# that do not need the tool subsystem must still run.
printf '\n=== a broken tools.py cannot take the hook or lint down ===\n'
BROKEN="$SANDBOX_ROOT/broken-reg"
mkdir -p "$BROKEN"
cp -r "$REPO_ROOT/." "$BROKEN/"
find "$BROKEN" -name __pycache__ -type d -prune -exec rm -rf {} + 2>/dev/null
printf 'raise ImportError("tools.py is broken on purpose")\n' > "$BROKEN/reglib/tools.py"
BR_REPO="$(mktemp -d "$SANDBOX_ROOT/broken-repo.XXXXXX")"
mkdir -p "$BR_REPO/src"; printf 'x = 1\n' > "$BR_REPO/src/a.py"
python3 -B "$BROKEN/reg.py" --root "$BR_REPO" init >/dev/null 2>&1
python3 -B "$BROKEN/reg.py" --root "$BR_REPO" new --kind fallback --title t \
    --disposition eliminated --affects src/a.py >/dev/null 2>&1
expect_pass "broken tools: lint runs with no manifest" \
    python3 -B "$BROKEN/reg.py" --root "$BR_REPO" lint -q
expect_pass "broken tools: query runs" \
    python3 -B "$BROKEN/reg.py" --root "$BR_REPO" query --file src/a.py -q
BR_HOOK="$(printf '{"hook_event_name":"PostToolUse","tool_input":{"file_path":"src/a.py"}}' \
    | python3 -B "$BROKEN/reg.py" --root "$BR_REPO" hook 2>/dev/null)"
expect_pass "broken tools: the hook still delivers the governing record" \
    grep -q 'FLBK-0001' <<<"$BR_HOOK"
expect_pass "broken tools: new allocates" \
    python3 -B "$BROKEN/reg.py" --root "$BR_REPO" new --kind fallback --title t2 \
        --disposition eliminated --affects src/a.py
# Asking for the broken subsystem reports the defect, never swallows it.
expect_fail "broken tools: reg tool list fails" \
    python3 -B "$BROKEN/reg.py" --root "$BR_REPO" tool list
BR_TOOL_ERR="$(python3 -B "$BROKEN/reg.py" --root "$BR_REPO" tool list 2>&1)"
expect_pass "broken tools: ... and names the module" \
    grep -q 'tools.py is broken on purpose' <<<"$BR_TOOL_ERR"

printf '\n=== tools: off ===\n'

# ADR-0270, ADR-0469. With tools ON the malformed line is a lint ERROR, so the
# green `off` assertion proves the rules were skipped, not that the repo is clean.
OFF="$(new_repo)"
mkdir -p "$OFF/bin"
cat > "$OFF/bin/offtool" <<'OFFEOF'
#!/usr/bin/env bash
echo "offtool 3.1.4"
OFFEOF
chmod +x "$OFF/bin/offtool"
use_sandbox_path "$OFF"
reg_q "$OFF" tool add offtool
printf 'garbage with spaces not tabs\n' >> "$OFF/.reg/tools"
expect_fail "with tools on, a malformed manifest line is a lint error" \
    reg_q "$OFF" lint
printf 'tools: off\n' >> "$OFF/.reg/config"
expect_pass "with tools: off the tool rules are skipped" \
    reg_q "$OFF" lint
expect_fail "reg tool list exits non-zero" \
    reg_q "$OFF" tool list
stderr_to "$OFF/off.txt" "$OFF" tool list
expect_pass "and says why" \
    grep -q 'tools are off in .reg/config' "$OFF/off.txt"
expect_eq "the exit code is 2" \
    "2" "$(reg_q "$OFF" tool list; echo $?)"
# Every subcommand, through the one gate. probe and discover would otherwise
# exit 0 here, so a failure can only be the refusal.
expect_fail "reg tool probe is refused too" reg_q "$OFF" tool probe offtool
expect_fail "reg tool discover is refused too" reg_q "$OFF" tool discover
expect_fail "reg tool add is refused too" reg_q "$OFF" tool add another
expect_fail "... and the refused add wrote nothing" \
    grep -q '^another' "$OFF/.reg/tools"
expect_pass "the manifest is left on disk" test -f "$OFF/.reg/tools"
# Back on with no other edit: the red case returning proves the key did it.
grep -v '^tools: off$' "$OFF/.reg/config" > "$OFF/config.on"
mv "$OFF/config.on" "$OFF/.reg/config"
expect_fail "removing the key restores the lint error" reg_q "$OFF" lint
expect_pass "... and reg tool list works again" reg_q "$OFF" tool list

# The gate reads `tools_mode`, not the manifest-and-config predicate: with no
# manifest yet that predicate is False and would let `tool add` through.
NOMAN="$(new_repo)"
printf 'tools: off\n' >> "$NOMAN/.reg/config"
expect_fail "tools: off with no manifest still refuses tool add" \
    reg_q "$NOMAN" tool add sometool
expect_fail "... and declared nothing" test -f "$NOMAN/.reg/tools"

printf '\n=== only tool probe and capture run a declared tool ===\n'
# A checkout supplies its own .reg/tools, so running a tool it declares is
# running code the checkout chose. Only `reg tool probe` and `reg tool capture`
# may (tools.py _read_version, _run_help, _git_rev); every read-only pass
# works from the capture on disk (TODO-0583). The fake tool used above logs
# nothing, so a pass that started running it would still go green: this one
# leaves a marker on ANY invocation.

DRUN="$(new_repo)"
fake_tool "$DRUN" marktool "marktool 3.1.0" "Usage: marktool [--input FILE]"
use_sandbox_path "$DRUN"
expect_pass "never-run: setup tool add marktool" reg_q "$DRUN" tool add marktool
expect_pass "never-run: setup tool capture marktool" reg_q "$DRUN" tool capture marktool
expect_pass "never-run: the capture exists" test -d "$DRUN/docs/help/marktool/3.1.0"
RAN="$SANDBOX_ROOT/marktool-ran"
cat > "$DRUN/bin/marktool" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> '$RAN'
case "\$1" in --version) echo 'marktool 3.1.0' ;; *) echo 'Usage: marktool [--input FILE]' ;; esac
EOF
chmod +x "$DRUN/bin/marktool"
printf '#!/usr/bin/env bash\nmarktool --inptu x\n' > "$DRUN/src/run.sh"
expect_pass "never-run: setup new --kind decision" reg_q "$DRUN" new --kind decision --title 'run.sh calls marktool' --affects 'src/run.sh' \
    --disposition accepted --reason r --reopen-when w
expect_pass "never-run: setup tool probe marktool" reg_q "$DRUN" tool probe marktool
expect_pass "never-run: the marker works -- probe, which may run the tool, left it" test -s "$RAN"
rm -f "$RAN"

# A failed invocation could leave the marker empty without reading the
# manifest. Require both the command status and evidence from its output.
read_pass() {
    local expected="$1" out
    shift
    out="$(reg "$DRUN" "$@")" && [[ "$out" == *"$expected"* ]]
}
expect_fail "never-run: a rejected invocation fails the control" \
    read_pass "" suggest --invalid-test-option src/run.sh
expect_pass "never-run: lint completes" read_pass "no findings" lint
expect_pass "never-run: lint also completes with warnings as errors" \
    read_pass "no findings" lint --warnings-as-errors
expect_pass "never-run: query by file" read_pass "run.sh calls marktool" query --file src/run.sh
expect_pass "never-run: open query" read_pass "no records" query --open
expect_pass "never-run: file scan" read_pass "not in marktool help" scan src/run.sh
expect_pass "never-run: repository scan" read_pass "not in marktool help" scan
expect_pass "never-run: suggestions" read_pass "1 scanned file" suggest src/run.sh
# Local integration warnings can change doctor's status. Check it against
# the reported severity, and require the tools check to have run.
DOCTOR="$(reg "$DRUN" doctor --json)"; RC=$?
expect_pass "never-run: doctor ran its tool check" jq -e --argjson rc "$RC" \
    '(.checks | any(.check == "tools")) and
     ($rc == (if .severity == "warn" or .severity == "fail" then 1 else 0 end))' <<<"$DOCTOR"
expect_pass "never-run: list" read_pass "marktool" tool list
expect_pass "never-run: show" read_pass "docs/help/marktool/3.1.0" tool show marktool
expect_pass "never-run: flags" read_pass "1 unknown flag" tool flags src/run.sh
for event in PostToolUse UserPromptSubmit; do
    payload="$(jq -cn --arg e "$event" --arg cwd "$DRUN" \
        '{hook_event_name:$e,cwd:$cwd,tool_input:{file_path:"src/run.sh"},prompt:"fix src/run.sh"}')"
    HOOK_NOW="$(REG_HOOK_NO_DEDUP=1 reg "$DRUN" hook <<<"$payload")"
    expect_eq "never-run: $event hook completed" 0 "$?"
    expect_pass "never-run: $event read the capture" \
        grep -q 'docs/help/marktool/3.1.0' <<<"$HOOK_NOW"
done
expect_fail "never-run: lint, query, scan, suggest, doctor, the hook, tool list, show and flags ran nothing" \
    test -e "$RAN"
if [[ -e "$RAN" ]]; then printf '      invoked as: %s\n' "$(paste -sd '|' "$RAN")"; fi

test_summary
