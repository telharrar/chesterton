#!/usr/bin/env bash
# Description: The dates a record carries beyond `created` (TODO-0431).
#
# `created` was the only date, so "what changed this month" and "what has sat
# in-progress for weeks" could not be asked. Two dates now answer them, both
# written by the command that makes the change and never by hand:
#
#   updated  -- stamped by `reg set` and `reg supersede` on every record they
#               change. Never backfilled: an absent `updated` means no command
#               changed the record, so `--changed-since` counts it as unknown
#               rather than silently including or excluding it.
#   since    -- stamped on entering `in-progress`, removed on leaving it, and
#               read by `--stale` and the summary (SCHEMA.md promised the flag).
#
# Runnable directly; stdlib python3 only, like reg itself.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
REG="$REPO_ROOT/reg.py"

SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT
TODAY="$(date +%F)"

reg() { python3 -B "$REG_CLI" --root "$D" "$@"; }
file_of() { ls "$D"/docs/*/"$1"-*.md; }
field() { sed -n "s/^$2: //p" "$(file_of "$1")"; }
# Backdate a header field, as a record written months ago would read.
backdate() {
    python3 - "$(file_of "$1")" "$2" "$3" <<'PY'
import re, sys
p, key, val = sys.argv[1:]
t = open(p).read()
t, n = re.subn(rf"^{key}: .*$", f"{key}: {val}", t, count=1, flags=re.M)
if not n:
    t = t.replace("\ncreated:", f"\n{key}: {val}\ncreated:", 1)
open(p, "w").write(t)
PY
}

# TODO-0001 open, TODO-0002 open, ADR-0003 and ADR-0004 accepted -- all created long ago.
fresh() {
    D="$(mktemp -d "$SANDBOX/repo.XXXXXX")"
    mkdir -p "$D/src"; : > "$D/src/a.py"
    reg init >/dev/null 2>&1
    reg new --kind deferred --title 'One' --affects src/a.py --disposition open --created 2026-01-10 >/dev/null
    reg new --kind deferred --title 'Two' --affects src/a.py --disposition open --created 2026-01-10 >/dev/null
    reg new --kind decision --title 'Old' --affects src/a.py --disposition accepted --created 2026-01-10 >/dev/null
    reg new --kind decision --title 'New' --affects src/a.py --disposition accepted --created 2026-01-10 >/dev/null
}

printf 'updated\n'
fresh
expect_eq "reg new writes no updated; created is the date" "" "$(field TODO-0001 updated)"
reg set TODO-0001 --reason 'Why it waits.' >/dev/null
expect_eq "reg set stamps updated" "$TODAY" "$(field TODO-0001 updated)"
expect_eq "... and leaves created alone" "2026-01-10" "$(field TODO-0001 created)"
backdate TODO-0001 updated 2026-02-01
reg set TODO-0001 --reason 'Why it waits.' >/dev/null
expect_eq "a set that changes nothing does not re-date the record" "2026-02-01" \
    "$(field TODO-0001 updated)"
reg supersede ADR-0003 ADR-0004 >/dev/null
expect_eq "reg supersede stamps the old record" "$TODAY" "$(field ADR-0003 updated)"
expect_eq "... and the new one" "$TODAY" "$(field ADR-0004 updated)"
backdate TODO-0002 updated yesterday
expect_pass "lint refuses an updated that is not YYYY-MM-DD" \
    grep -q "bad-date.*updated 'yesterday'" <<<"$(reg lint 2>&1)"

printf 'since follows in-progress\n'
fresh
reg set TODO-0001 --disposition in-progress >/dev/null
expect_eq "entering in-progress stamps since" "$TODAY" "$(field TODO-0001 since)"
reg set TODO-0001 --disposition 'done' --reopen-when 'It regrows.' >/dev/null
expect_eq "leaving it removes since" "" "$(field TODO-0001 since)"
reg set TODO-0002 --disposition in-progress --since 2026-03-01 --owner me >/dev/null
expect_eq "an explicit --since wins" "2026-03-01" "$(field TODO-0002 since)"
expect_fail "--since outside in-progress is refused" reg set ADR-0003 --since 2026-03-01
reg new --kind deferred --title 'Started' --affects src/a.py --disposition in-progress >/dev/null
expect_eq "reg new --disposition in-progress stamps since" "$TODAY" "$(field TODO-0005 since)"

printf 'query --stale\n'
# TODO-0002 in progress since March (stale); TODO-0005 since today (fresh);
# TODO-0001 is done. A hand-written in-progress record with no since is undated.
reg new --kind deferred --title 'Undated' --affects src/a.py --disposition open >/dev/null
backdate TODO-0006 disposition in-progress
out="$(reg query --stale --ids 2>"$SANDBOX/err")"
expect_eq "--stale lists the old one and the undated one" "TODO-0002 TODO-0006 " "$(tr '\n' ' ' <<<"$out")"
expect_pass "... and says an undated record is not taken as fresh" \
    grep -q "1 in-progress record(s) carry no \`since\`" "$SANDBOX/err"
expect_eq "--stale 365 keeps only the undated one" "TODO-0006 " \
    "$(reg query --stale 365 --ids 2>/dev/null | tr '\n' ' ')"
expect_pass "the summary counts them" grep -qx "2 in progress for more than 30 days (reg query --stale)" \
    <<<"$(reg query --summary)"
expect_eq "... and so does its JSON" "2" \
    "$(reg query --summary --json | python3 -c 'import json,sys; print(json.load(sys.stdin)["stale"])')"

printf 'query --changed-since\n'
fresh
reg set TODO-0001 --reason 'Why it waits.' >/dev/null
reg new --kind deferred --title 'Brand new' --affects src/a.py --disposition open >/dev/null
out="$(reg query --changed-since "$TODAY" --ids 2>"$SANDBOX/err")"
expect_eq "changed today, or created today" "TODO-0001 TODO-0005 " "$(tr '\n' ' ' <<<"$out")"
expect_pass "the older unchanged records are counted as unknown, not dropped silently" \
    grep -q "^reg query: 3 record(s) predate $TODAY and carry no \`updated\` date" "$SANDBOX/err"
expect_eq "a malformed date is a usage error" 2 \
    "$(reg query --changed-since yesterday >/dev/null 2>&1; echo $?)"

test_summary
