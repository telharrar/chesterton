#!/usr/bin/env bash
# Description: `reg doctor` -- the drift report, and the promise that it only reports.
#
# `reg doctor` reports and never repairs, and exits 0 healthy and 1 on something
# to look at. This suite pins that contract: that `info` NEVER moves the exit code (a
# permanent rc=1 on a shipped default is how a check teaches you to stop reading
# it), that nothing the command touches is written, and that each check reports
# the state it is for rather than the state next to it.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"

REG="$REPO_ROOT/reg.py"
[[ -f "$REG" ]] || { printf 'missing: %s\n' "$REG"; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# The hook's state directory is per-user and SHARED WITH THE REAL SESSION, and
# one of these checks reports on it -- so without this every section below would
# depend on whatever the real /run/user/<uid>/reg-hook happens to hold,
# including whether the real hook has ever crashed. Point it at scratch for the
# whole suite; the hook-state section manipulates this one.
export XDG_RUNTIME_DIR="$WORK/xdg"
mkdir -p "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"

# Two more environment leaks, for the same reason XDG_RUNTIME_DIR is pinned:
# an unrecognised REG_ALLOCATE_FROM appends a config note, which makes the
# `config` check WARN and flips the clean fixture's exit code; REG_TRACE_LOAD
# injects lines into the captured report, which the `lacks_line` assertions
# below and the check_count assertion in a later task both read.
unset REG_ALLOCATE_FROM REG_TRACE_LOAD
# And the Claude settings the claude-hook check reads: the user's real
# ~/.claude would otherwise decide that check's answer in every section.
export CLAUDE_CONFIG_DIR="$WORK/claude"
mkdir -p "$CLAUDE_CONFIG_DIR"
# The same for Codex's directory, which the codex-hook check reads.
export CODEX_HOME="$WORK/codex"

# A scratch registry with one valid record. Its own git root, so the upward
# search cannot reach this repository's config (tests/test_reg_paths.sh).
# $2 is appended verbatim to .reg/config, which is how each section below puts
# the registry into the one state its check is about.
mk_registry() {
    local dir="$1" extra="${2-}"
    # `docs/adr` because the config below DECLARES it, and a declared
    # directory that is not there is refused (ADR-0347).
    rm -rf "$dir"; mkdir -p "$dir/.reg" "$dir/docs/registry" "$dir/docs/adr" "$dir/src"
    ( cd "$dir" && git init -q . )
    # The anchor has to resolve: lint blocks on a glob matching no extant path,
    # and a fixture that fails for that reason tells us nothing about doctor.
    printf '#!/usr/bin/env bash\ntrue\n' > "$dir/src/a.sh"
    { printf 'schema: 1\nrecord_dirs:\n  - docs/registry\nadr_dir: docs/adr\nlangset: shell\n'
      [[ -n "$extra" ]] && printf '%s\n' "$extra"
    } > "$dir/.reg/config"
    cat > "$dir/docs/registry/ASMP-0001-x.md" <<'EOF'
---
id: ASMP-0001
kind: assumption
title: A record the doctor must read without complaint
disposition: accepted
reason: Present so an empty registry is distinguishable from a clean one.
reopen_when: Never; this is a fixture.
affects:
  - src/a.sh
created: 2026-01-01
---
Body.
EOF
}

# Run `reg doctor` in $1. Report lands in $OUT, exit code in $DOC_RC.
doctor() {
    local dir="$1"; shift
    OUT="$( cd "$dir" && python3 -B "$REG_CLI" doctor "$@" 2>&1 )"
    DOC_RC=$?
}

# `expect_pass` runs a COMMAND, not a shell string, so a grep over the captured
# report needs a function to be. Both read the global $OUT that `doctor` set.
# A here-string, not `printf | grep -q`: grep -q exits at the first match, and
# under pipefail the printf still writing the rest of the report dies of
# SIGPIPE, so a line that IS there sometimes reads as exit 141.
has_line()   { grep -q "$1" <<<"$OUT"; }
lacks_line() { ! grep -q "$1" <<<"$OUT"; }
# How many check lines the report printed. Every check reports, always.
check_count() { printf '%s\n' "$OUT" | grep -c '^\['; }

echo "== a registry with nothing wrong =="

mk_registry "$WORK/clean"
doctor "$WORK/clean"
expect_eq "a clean registry exits 0" "0" "$DOC_RC"
expect_pass "the config check is ok"  has_line '^\[ok  \] config:'
expect_pass "the schema check is ok"  has_line '^\[ok  \] schema:'
expect_pass "the tally line is printed" has_line '^doctor: '

echo "== a key Config ignored =="

# `allocate_from` tolerates an unknown value and NOTES it -- the config still
# loads, the policy is silently the default, and nothing but this check says so.
mk_registry "$WORK/badkey" "allocate_from: somewhere"
doctor "$WORK/badkey"
expect_eq "an ignored key exits 1" "1" "$DOC_RC"
expect_pass "the config check warns"       has_line '^\[warn\] config:'
expect_pass "the ignored entry is named"   has_line 'allocate_from'

echo "== a key name Config never heard of =="

# `Config` notes a bad VALUE of a key it knows; a key whose NAME it does not
# know produces no note at all -- `merged.update(data)` takes any key and
# nothing reads it again. So `render_targts: claude` used to print "every key
# understood" beside "render_targets is unset", rc 0: the typo invisible and its
# consequence framed as a deliberate choice. The check compares the written key
# names against DEFAULT_CONFIG for exactly that.
mk_registry "$WORK/typokey" "render_targts: claude"
doctor "$WORK/typokey"
expect_eq "a misspelt key name exits 1" "1" "$DOC_RC"
expect_pass "the config check warns over it" has_line '^\[warn\] config:'
expect_pass "the unrecognised key is named"  has_line 'unrecognised key: render_targts'
# The summary is the half that was wrong: it claimed every key was understood
# while this one was not. A `[warn]` that still said so would be no better.
expect_pass "it no longer claims every key was understood" \
    lacks_line 'every key understood'

echo "== an undeclared record schema =="

mk_registry "$WORK/noschema"
# An ABSENT key reads as this reg's own schema, which is correct and not a
# defect -- so it is info, and info must not move the exit code.
grep -v '^schema:' "$WORK/noschema/.reg/config" > "$WORK/noschema/.reg/config.new"
mv "$WORK/noschema/.reg/config.new" "$WORK/noschema/.reg/config"
doctor "$WORK/noschema"
expect_eq "an absent schema key does not move the exit code" "0" "$DOC_RC"
expect_pass "the schema check is info" has_line '^\[info\] schema:'

# A schema key that is PRESENT but unreadable. This is NOT the absent-key path
# and must not be made into one: the key exists to say which schema the registry
# was WRITTEN against, so a reg that invents that number on the author's behalf
# has answered its own question -- and then parses every record against a schema
# nobody declared. `Config.load` therefore REFUSES, the same way it refuses a
# schema higher than it reads, and doctor never runs. An earlier draft degraded
# this to `info` beside an absent key and these assertions pinned that; the
# owner overruled it on 2026-09-18. The absent key above stays the compatibility
# path -- saying nothing is not the same as saying something unreadable.
mk_registry "$WORK/badschema" ""
sed -i 's/^schema: 1$/schema: one/' "$WORK/badschema/.reg/config"
doctor "$WORK/badschema"
expect_eq "an unreadable schema value refuses the command" "1" "$DOC_RC"
expect_pass "the refusal names the schema key"  has_line '^reg: schema:'
expect_pass "the unusable value is quoted back" has_line "'one' is not an integer"
# No report at all, rather than a report carrying one bad line: every check
# below it would be reporting on records parsed against a guessed schema.
expect_eq "no check line is printed at all" "0" "$(check_count)"
expect_pass "it is a refusal, not an unhandled exception" \
    lacks_line 'Traceback (most recent call last)'

echo "== --json is one object with a stable set of keys =="

# `expect_pass` runs a command, so the python assertion goes through a helper
# that reads the captured $JSON.
json_assert() { printf '%s' "$JSON" | python3 -c "$1"; }

mk_registry "$WORK/json"
JSON="$( cd "$WORK/json" && python3 -B "$REG_CLI" doctor --json 2>/dev/null )"
JSON_RC=$?
# The capture above discards status and stderr, so without these two a traceback
# would reach the reader only as an opaque "does not parse". `--json` changes
# how the findings are PRINTED and nothing about how they are judged, so its
# exit code must be the report's for the same fixture.
expect_eq "--json on a clean fixture exits 0" "0" "$JSON_RC"
doctor "$WORK/json"
expect_eq "--json and the report agree on the exit code" "$DOC_RC" "$JSON_RC"
expect_pass "--json parses as JSON" json_assert \
    'import json,sys; json.load(sys.stdin)'
expect_pass "--json carries an overall severity" json_assert \
    'import json,sys; d=json.load(sys.stdin); assert d["severity"] in ("ok","info","warn","fail")'
expect_pass "every check carries all five fields" json_assert \
    'import json,sys; d=json.load(sys.stdin); assert all(set(c)=={"check","severity","summary","detail","remedy"} for c in d["checks"])'
expect_pass "check slugs are unique" json_assert \
    'import json,sys; d=json.load(sys.stdin); s=[c["check"] for c in d["checks"]]; assert len(s)==len(set(s))'
expect_pass "the overall severity is the worst one present" json_assert \
    'import json,sys; o={"ok":0,"info":1,"warn":2,"fail":3}; d=json.load(sys.stdin); assert o[d["severity"]]==max(o[c["severity"]] for c in d["checks"])'

echo "== --quiet prints only what is not ok =="

mk_registry "$WORK/quiet"
doctor "$WORK/quiet" --quiet
# First, or "hides ok lines" is satisfied by a command that died before printing
# anything -- absence of a line is only evidence when the command ran.
expect_eq "--quiet on a clean fixture exits 0" "0" "$DOC_RC"
expect_pass "--quiet hides ok lines"       lacks_line '^\[ok  \]'
expect_pass "--quiet still prints the tally" has_line '^doctor: '

echo "== doctor writes nothing =="

# EVERY check must run under the snapshot, and two of them used to return early
# here. With no `render_targets` the render check never reached the closure that
# calls back into reg.py's renderer, and with no `.reg/tools` the tools check
# never reached PATH -- so the one check that renders and the one that touches
# the machine were both OUTSIDE the only assertion that pins "nothing is
# written". They are the two most likely to write, which is what made their
# absence worth fixing rather than noting.
mk_registry "$WORK/ro" "render_targets:
  - claude"
printf '# name\tpolicy\tversion_cmd\ngit\tany\t--version\n' > "$WORK/ro/.reg/tools"

# BOTH trees the command can reach, not just the registry it is run in. The
# hook's dedup state lives under $XDG_RUNTIME_DIR, which is a SIBLING of the
# fixture -- so a walk rooted at the registry misses precisely the write that
# matters here: a check that REPORTS on the hook state directory and creates it
# on the way past. `.git` is pruned by name at any depth rather than as `./.git`
# at the top, because this base has a git root nested under it.
ro_snapshot() {
    find "$WORK/ro" "$WORK/xdg" -name .git -prune -o -printf '%p %T@\n' | sort
}

# The state directory must be ABSENT before the snapshot, or this fixture asks
# the wrong question. An earlier section's run may already have created it, and
# `mkdir -p` over an extant directory moves no mtime -- so with it present the
# assertion tests "does doctor create it a SECOND time?", which nothing ever
# does. Measured: a doctor that creates it does so on its first run only. This
# is the one place in the suite that resets it. Nothing may be inserted between
# this reset and the BEFORE snapshot below: anything that runs in the gap and
# creates the directory disarms the assertion, and no test fails to say so.
rm -rf "$WORK/xdg/reg-hook"

BEFORE="$( ro_snapshot )"
( cd "$WORK/ro" && python3 -B "$REG_CLI" doctor >/dev/null 2>&1 )
( cd "$WORK/ro" && python3 -B "$REG_CLI" doctor --json >/dev/null 2>&1 )
AFTER="$( ro_snapshot )"
expect_eq "no file is created, removed or touched" "$BEFORE" "$AFTER"

# The assertion above is worth exactly as many checks as actually ran under it,
# and nothing in a snapshot comparison says when one stopped running. So pin the
# count, and pin the two branches this fixture exists to reach: an early-returned
# render check reports `info ... unset` and an early-returned tools check reports
# `info ... off by construction`, so a later edit that takes either back there
# fails here instead of silently narrowing the guard.
doctor "$WORK/ro"
expect_eq "all seventeen checks ran under the snapshot" "17" "$(check_count)"
expect_pass "render went through the renderer, not its unset early return" \
    has_line '^\[warn\] render:'
expect_pass "tools probed PATH, not its no-manifest early return" \
    has_line '^\[ok  \] tools:'

echo "== the prose-budget baseline =="

# A `reason` well over the 400-char default, so the ratchet has something to
# hold. printf rather than a heredoc: the length has to be obviously over, and
# visible here.
long_reason() { printf 'x%.0s' $(seq 1 500); }

mk_registry "$WORK/newfield"
sed -i "s/^reason: .*/reason: $(long_reason)/" \
    "$WORK/newfield/docs/registry/ASMP-0001-x.md"
doctor "$WORK/newfield"
expect_eq "an over-budget field with no baseline exits 1" "1" "$DOC_RC"
expect_pass "it FAILs -- lint blocks on exactly this" has_line '^\[FAIL\] budget:'
expect_pass "the record and field are named"          has_line 'ASMP-0001 reason'

# The `--json` section above runs on an all-ok fixture, where "the worst
# severity" reduces to max(0,0) -- true of a hardcoded "ok" too. This fixture is
# the suite's first `fail`, so it is the first place `worst()` can be caught
# returning anything but the right answer.
JSON="$( cd "$WORK/newfield" && python3 -B "$REG_CLI" doctor --json 2>/dev/null )"
expect_pass "--json reports the worst severity, not a hardcoded ok" json_assert \
    'import json,sys; d=json.load(sys.stdin); assert d["severity"]=="fail", d["severity"]'

mk_registry "$WORK/grandfathered"
sed -i "s/^reason: .*/reason: $(long_reason)/" \
    "$WORK/grandfathered/docs/registry/ASMP-0001-x.md"
printf 'ASMP-0001 reason\n' > "$WORK/grandfathered/.reg/budget-baseline"
doctor "$WORK/grandfathered"
expect_eq "a grandfathered field does not move the exit code" "0" "$DOC_RC"
expect_pass "the budget check is ok" has_line '^\[ok  \] budget:'

mk_registry "$WORK/longbody"
printf '\n%s\n' "$(printf 'word %.0s' $(seq 1 300))" >> "$WORK/longbody/docs/registry/ASMP-0001-x.md"
printf 'ASMP-0001 body\n' > "$WORK/longbody/.reg/budget-baseline"
doctor "$WORK/longbody"
expect_eq "a grandfathered long body does not move the exit code" "0" "$DOC_RC"
expect_pass "... and its body entry is not called stale" has_line '^\[ok  \] budget:'

mk_registry "$WORK/bodyonly" "field_budget: 0"
printf '\n%s\n' "$(printf 'word %.0s' $(seq 1 300))" >> "$WORK/bodyonly/docs/registry/ASMP-0001-x.md"
printf 'ASMP-0001 body\n' > "$WORK/bodyonly/.reg/budget-baseline"
doctor "$WORK/bodyonly"
expect_eq "field_budget 0 with only body entries does not move the exit code" "0" "$DOC_RC"
expect_pass "... and never suggests deleting the baseline" \
    bash -c '! grep -q "delete" <<<"$1"' _ "$OUT"

mk_registry "$WORK/stalebase"
# The field is WITHIN budget; the baseline still names it.
printf 'ASMP-0001 reason\n' > "$WORK/stalebase/.reg/budget-baseline"
doctor "$WORK/stalebase"
expect_eq "a stale baseline entry exits 1" "1" "$DOC_RC"
expect_pass "a stale entry warns rather than fails" has_line '^\[warn\] budget:'
expect_pass "the remedy is the exact command"       has_line 'reg lint --write-baseline'

mk_registry "$WORK/budgetoff" "field_budget: 0"
printf 'ASMP-0001 reason\n' > "$WORK/budgetoff/.reg/budget-baseline"
doctor "$WORK/budgetoff"
expect_pass "a baseline nothing consults warns" has_line '^\[warn\] budget:'

mk_registry "$WORK/budgetoff2" "field_budget: 0"
doctor "$WORK/budgetoff2"
expect_eq "budget 0 with no baseline is info, not a finding" "0" "$DOC_RC"
expect_pass "the budget check is info" has_line '^\[info\] budget:'

echo "== langsets: every named one must load, and the fallback is named =="

mk_registry "$WORK/badlang"
sed -i 's/^langset: shell$/langset: klingon/' "$WORK/badlang/.reg/config"
doctor "$WORK/badlang"
expect_eq "a langset with no rules exits 1" "1" "$DOC_RC"
expect_pass "it FAILs -- those files are silently unscanned" has_line '^\[FAIL\] langset:'
expect_pass "the unloadable name is printed"                 has_line 'klingon'

mk_registry "$WORK/fallback"
# Extensionless and no shebang: nothing but `langset: shell` decides this file.
printf 'PATH=/usr/bin\n' > "$WORK/fallback/profile_fragment"
doctor "$WORK/fallback"
expect_eq "the fallback census does not move the exit code" "0" "$DOC_RC"
expect_pass "the langset check is info"              has_line '^\[info\] langset:'
expect_pass "the file the fallback decided is named" has_line 'profile_fragment'
expect_pass "a file with a real extension is not blamed on the fallback" \
    lacks_line 'src/a\.sh'

echo "== render targets =="

mk_registry "$WORK/notargets"
doctor "$WORK/notargets"
expect_eq "render_targets unset does NOT move the exit code" "0" "$DOC_RC"
expect_pass "an unset render_targets is info, not a finding" has_line '^\[info\] render:'
expect_pass "it says the blocking hook checks nothing"       has_line 'no-op'

mk_registry "$WORK/badtarget" "render_targets:
  - emacs"
doctor "$WORK/badtarget"
expect_eq "an unknown render target exits 1" "1" "$DOC_RC"
expect_pass "an unknown target FAILs" has_line '^\[FAIL\] render:'

mk_registry "$WORK/unrendered" "render_targets:
  - claude"
doctor "$WORK/unrendered"
expect_eq "a target set but never rendered exits 1" "1" "$DOC_RC"
expect_pass "missing rendered files warn" has_line '^\[warn\] render:'

( cd "$WORK/unrendered" && python3 -B "$REG_CLI" render >/dev/null 2>&1 )
doctor "$WORK/unrendered"
expect_eq "after rendering, the check is clean" "0" "$DOC_RC"
expect_pass "the render check is ok" has_line '^\[ok  \] render:'

echo "== the verify runner =="

mk_registry "$WORK/verifyoff"
doctor "$WORK/verifyoff"
expect_eq "verify disabled does NOT move the exit code" "0" "$DOC_RC"
expect_pass "a disabled runner is info"   has_line '^\[info\] verify:'
expect_pass "it says what disabled means" has_line 'runs none'

mk_registry "$WORK/verifyon" "verify: enabled"
doctor "$WORK/verifyon"
expect_eq "verify enabled does not move the exit code either" "0" "$DOC_RC"
expect_pass "an enabled runner counts the records that carry a check" \
    has_line '^\[ok  \] verify:.*carry a `check:`'
# The timeout decides what UNEVALUABLE means, so doctor names the effective one:
# the default when the key is absent, the key's value when it is written.
expect_pass "it names the default timeout" has_line '^\[ok  \] verify:.*killed after 30s'
mk_registry "$WORK/verifytimeout" $'verify: enabled\nverify_timeout: 150'
doctor "$WORK/verifytimeout"
expect_pass "it names a configured verify_timeout" has_line '^\[ok  \] verify:.*killed after 150s'

echo "== the retrieval hook's own state =="

# Self-contained about an ABSENT state directory: the first fixture below
# asserts that absence reports info, so reset it here rather than relying on an
# earlier section having done it.
rm -rf "$XDG_RUNTIME_DIR/reg-hook"

# $XDG_RUNTIME_DIR was pointed at scratch at the top of this suite, so what
# follows builds up the state directory the hook would have used, and every
# earlier section ran against an empty one.
mk_registry "$WORK/hookstate"
doctor "$WORK/hookstate"
expect_eq "an absent state directory does not move the exit code" "0" "$DOC_RC"
expect_pass "an absent state directory is info -- the hook has not run here" \
    has_line '^\[info\] hook-state:'
expect_pass "doctor did NOT create the state directory" \
    test ! -d "$XDG_RUNTIME_DIR/reg-hook"

mkdir -p "$XDG_RUNTIME_DIR/reg-hook"
chmod 700 "$XDG_RUNTIME_DIR/reg-hook"
: > "$XDG_RUNTIME_DIR/reg-hook/session-a"
: > "$XDG_RUNTIME_DIR/reg-hook/session-b"
doctor "$WORK/hookstate"
expect_eq "state files alone do not move the exit code" "0" "$DOC_RC"
expect_pass "the session count is reported" has_line '2 session state file'

printf 'Traceback (most recent call last):\n  boom\n' \
    > "$XDG_RUNTIME_DIR/reg-hook/errors.log"
doctor "$WORK/hookstate"
expect_eq "a hook that has been crashing exits 1" "1" "$DOC_RC"
expect_pass "a non-empty errors.log FAILs"    has_line '^\[FAIL\] hook-state:'
expect_pass "the last line of the log is shown" has_line 'boom'

rm -f "$XDG_RUNTIME_DIR/reg-hook/errors.log"
# What failed before reg.py could catch it lands in reg-hook.sh's stderr.log,
# which doctor did not read: an exec failure read as two session files.
printf 'reg-hook.sh: line 117: /x/reg: cannot execute: required file not found\n' \
    > "$XDG_RUNTIME_DIR/reg-hook/stderr.log"
doctor "$WORK/hookstate"
expect_eq "a hook failing before reg runs exits 1" "1" "$DOC_RC"
expect_pass "a non-empty stderr.log FAILs too" has_line '^\[FAIL\] hook-state: .*stderr.log'
expect_pass "...showing its last line" has_line 'cannot execute'
rm -f "$XDG_RUNTIME_DIR/reg-hook/stderr.log"
chmod 755 "$XDG_RUNTIME_DIR/reg-hook"
doctor "$WORK/hookstate"
expect_eq "a group-readable state directory exits 1" "1" "$DOC_RC"
expect_pass "a refused state directory warns -- dedup is silently off" \
    has_line '^\[warn\] hook-state:'
# Left clean and 0700 for the sections that follow: two session files, no
# errors.log, so hook-state reports info and does not move their exit codes.
chmod 700 "$XDG_RUNTIME_DIR/reg-hook"

echo "== the verify count's numerator =="

# `check_verify` excludes an EMPTY and a WHITESPACE-ONLY `check:`, not just an
# absent key -- a record whose check is a blank line is one nothing can run, and
# counting it would overstate how falsifiable the registry is. The clean
# fixture's single record carries no `check:` at all, so `0 of 1` satisfies any
# regex that only looks for the words; this is the fixture where the four cases
# are distinguishable and the NUMBER is pinned.
mk_registry "$WORK/checkcount" "verify: enabled"
mk_check_record() {
    # $1 dir, $2 numeric id, $3 the `check:` line verbatim ("" for no key).
    local dir="$1" n="$2" line="$3"
    { printf -- '---\nid: ASMP-%04d\nkind: assumption\n' "$n"
      printf 'title: A record for the verify numerator\n'
      printf 'disposition: accepted\n'
      printf 'reason: Present so the count has something to be wrong about.\n'
      printf 'reopen_when: Never; this is a fixture.\n'
      [[ -n "$line" ]] && printf '%s\n' "$line"
      printf 'affects:\n  - src/a.sh\ncreated: 2026-01-01\n---\nBody.\n'
    } > "$dir/docs/registry/ASMP-$(printf '%04d' "$n")-x.md"
}
mk_check_record "$WORK/checkcount" 2 'check: test -f src/a.sh'
mk_check_record "$WORK/checkcount" 3 'check: "   "'
mk_check_record "$WORK/checkcount" 4 'check: ""'
mk_check_record "$WORK/checkcount" 5 ''
doctor "$WORK/checkcount"
expect_eq "the numerator fixture does not move the exit code" "0" "$DOC_RC"
# Five records: the mk_registry one, plus the four above. Exactly ONE carries a
# check that is a command -- an implementation counting the KEY would say 3.
expect_pass "only a non-empty check counts toward the numerator" \
    has_line '^\[ok  \] verify:.*\b1 of 5 record(s) carry a `check:`'

echo "== the external-tool manifest =="

mk_registry "$WORK/notools"
doctor "$WORK/notools"
expect_eq "no .reg/tools does not move the exit code" "0" "$DOC_RC"
expect_pass "an absent manifest is info -- the subsystem is off by construction" \
    has_line '^\[info\] tools:'

mk_registry "$WORK/toolsoff" "tools: off"
printf '# name\tpolicy\tversion_cmd\ngit\tany\t--version\n' > "$WORK/toolsoff/.reg/tools"
doctor "$WORK/toolsoff"
expect_eq "tools: off does not move the exit code" "0" "$DOC_RC"
# The literal, not just the word "off": the no-manifest summary is "the tool
# subsystem is off by construction", so a `.*off` pattern matches BOTH info
# branches and separates neither from the other.
expect_pass "an off subsystem names the config key that turned it off" \
    has_line '^\[info\] tools: `tools: off` in \.reg/config'

mk_registry "$WORK/toolsok"
printf '# name\tpolicy\tversion_cmd\ngit\tany\t--version\n' > "$WORK/toolsok/.reg/tools"
doctor "$WORK/toolsok"
expect_eq "every tool present does not move the exit code" "0" "$DOC_RC"
expect_pass "the tools check is ok" has_line '^\[ok  \] tools:'

mk_registry "$WORK/toolsgone"
printf '# name\tpolicy\tversion_cmd\nnosuchtool-xyzzy\tany\t--version\n' \
    > "$WORK/toolsgone/.reg/tools"
doctor "$WORK/toolsgone"
expect_eq "an absent tool is NOT a finding -- the manifest is shared" "0" "$DOC_RC"
expect_pass "an absent tool is info"  has_line '^\[info\] tools:'
expect_pass "the absent tool is named" has_line 'nosuchtool-xyzzy'

# `pin` was removed; a manifest still naming it loads, and doctor says the
# value is inert -- as info, never as something that moves the exit code.
mk_registry "$WORK/toolspin"
printf '# name\tpolicy\tversion_cmd\ngit\tpin\t--version\n' > "$WORK/toolspin/.reg/tools"
doctor "$WORK/toolspin"
expect_eq "a leftover pin does not move the exit code" "0" "$DOC_RC"
# The note rides in the detail of whatever the check finds, so here, with git
# on PATH, the headline is the ok one and the pin line sits under it.
expect_pass "a leftover pin is noted" has_line 'no longer has any effect'
expect_pass "the pinned tool is named" has_line 'pinned: git'

# The pin note must not stand in for the absent-tools report: its remedy says
# "leave it", and an upgrader who does would otherwise never see that line again.
mk_registry "$WORK/toolspingone"
printf '# name\tpolicy\tversion_cmd\ngit\tpin\t--version\nnosuchtool-xyzzy\tany\t--version\n' \
    > "$WORK/toolspingone/.reg/tools"
doctor "$WORK/toolspingone"
expect_eq "a leftover pin beside an absent tool does not move the exit code" "0" "$DOC_RC"
expect_pass "the absent-tools headline still appears beside a leftover pin" \
    has_line '^\[info\] tools: 1 of 2 declared tool(s) are not on this machine'
expect_pass "the pin note still appears beside an absent tool" has_line 'no longer has any effect'
expect_pass "the absent tool is named beside a leftover pin" has_line 'absent: nosuchtool-xyzzy'

# The ONLY branch of `check_tools` that moves the exit code, and the reason the
# `if errors:` test comes BEFORE `if not specs:`: a manifest whose every line is
# malformed loads zero specs, so with the tests the other way round this fixture
# would report "no .reg/tools; the tool subsystem is off by construction" -- a
# calm `info` over a file that exists and is broken. The rc assertion is what
# tells the two apart; `[warn]` alone would not.
mk_registry "$WORK/toolsbad"
# A space fails tools.py's _VALID_NAME (^[A-Za-z0-9][A-Za-z0-9_.+-]*$), which is
# what puts the line in `store.tool_errors` rather than in `store.tools`.
printf '# name\tpolicy\tversion_cmd\nnot a name\tany\t--version\n' \
    > "$WORK/toolsbad/.reg/tools"
doctor "$WORK/toolsbad"
expect_eq "an unreadable manifest line DOES move the exit code" "1" "$DOC_RC"
expect_pass "a line that could not be read warns" has_line '^\[warn\] tools:'
expect_pass "the offending line is named, with its line number" \
    has_line '\.reg/tools:2: not a tool name'

echo "== gate: is anything running reg lint? (TODO-0436) =="

mk_registry "$WORK/gate"
doctor "$WORK/gate"
expect_pass "no gate anywhere is info, with the command that adds one" \
    has_line '^\[info\] gate: nothing runs reg lint as a gate here'
expect_eq "...and does not move the exit code" "0" "$DOC_RC"
printf 'default_install_hook_types: [pre-commit, pre-push]\nrepos:\n  - repo: x\n    hooks:\n      - id: reg-lint\n' \
    > "$WORK/gate/.pre-commit-config.yaml"
doctor "$WORK/gate"
expect_eq "configured but not installed exits 1" "1" "$DOC_RC"
expect_pass "...a FAIL naming every stage git has no hook for" \
    has_line '^\[FAIL\] gate: reg-lint is configured but git runs no hook for: pre-commit, pre-push'
printf '#!/bin/sh\n' > "$WORK/gate/.git/hooks/pre-commit"
chmod +x "$WORK/gate/.git/hooks/pre-commit"
doctor "$WORK/gate"
expect_pass "one stage installed, the other still named" \
    has_line '^\[FAIL\] gate: .*no hook for: pre-push$'
mkdir -p "$WORK/gate/githooks"
cp "$WORK/gate/.git/hooks/pre-commit" "$WORK/gate/githooks/pre-commit"
cp "$WORK/gate/.git/hooks/pre-commit" "$WORK/gate/githooks/pre-push"
git -C "$WORK/gate" config core.hooksPath githooks
doctor "$WORK/gate"
expect_pass "core.hooksPath is honoured" \
    has_line '^\[ok  \] gate: reg-lint is configured and installed for: pre-commit, pre-push'
rm -f "$WORK/gate/.pre-commit-config.yaml"
mkdir -p "$WORK/gate/.github/workflows"
printf 'jobs:\n  lint:\n    steps:\n      - run: reg lint\n' > "$WORK/gate/.github/workflows/ci.yml"
doctor "$WORK/gate"
expect_pass "a CI workflow running reg lint is a gate" \
    has_line '^\[ok  \] gate: reg lint runs in CI (.github/workflows/ci.yml)'

echo "== claude-hook: wired, and to a reg that exists? (TODO-0436) =="

mk_registry "$WORK/chook"
doctor "$WORK/chook"
expect_pass "no hook is info" has_line '^\[info\] claude-hook: no Claude Code hook calls reg'
hook_settings() {  # hook_settings <reg> [hook script]
    printf '{"hooks":{"PostToolUse":[{"matcher":"Edit","hooks":[{"type":"command","command":"env REG_BIN=%s bash %s"}]}]}}' \
        "$1" "${2:-$REPO_ROOT/integrations/claude/reg-hook.sh}" > "$CLAUDE_CONFIG_DIR/settings.json"
}
hook_settings "$REG"
doctor "$WORK/chook"
expect_pass "wired to a reg that exists is ok" has_line '^\[ok  \] claude-hook: the Claude Code hook is wired'
hook_settings "$WORK/gone/reg.py"
doctor "$WORK/chook"
expect_eq "wired to a reg that is gone exits 1" "1" "$DOC_RC"
expect_pass "...a warn naming the missing path" has_line "REG_BIN=$WORK/gone/reg.py"
printf '#!/usr/bin/env bash\n' > "$WORK/noexec-reg"
hook_settings "$WORK/noexec-reg"
doctor "$WORK/chook"
expect_pass "wired to a reg that cannot be executed warns" has_line "REG_BIN=$WORK/noexec-reg (not executable)"
hook_settings "$REG" "$WORK/moved-clone/integrations/claude/reg-hook.sh"
doctor "$WORK/chook"
expect_eq "wired to a reg-hook.sh that is gone exits 1" "1" "$DOC_RC"
expect_pass "...a warn naming the script" has_line "moved-clone/integrations/claude/reg-hook.sh is not there"
rm -f "$CLAUDE_CONFIG_DIR/settings.json"

# The plugin (ADR-0523) carries its own hook, which no settings file lists:
# enabledPlugins is what says it is on.
printf '{"enabledPlugins":{"chesterton@chesterton":true}}' > "$CLAUDE_CONFIG_DIR/settings.json"
doctor "$WORK/chook"
expect_pass "the plugin alone is ok" \
    has_line '^\[ok  \] claude-hook: the chesterton plugin delivers the records'
printf '{"enabledPlugins":{"chesterton@chesterton":false}}' > "$CLAUDE_CONFIG_DIR/settings.json"
doctor "$WORK/chook"
expect_pass "a disabled plugin is not a hook" has_line '^\[info\] claude-hook: no Claude Code hook calls reg'
mkdir -p "$WORK/chook/.claude"
printf '{"enabledPlugins":{"chesterton@some-mirror":true}}' > "$WORK/chook/.claude/settings.json"
doctor "$WORK/chook"
expect_pass "the plugin enabled for the project, from any marketplace, is ok" \
    has_line '^\[ok  \] claude-hook: the chesterton plugin delivers the records'
rm -rf "$WORK/chook/.claude"
printf '{"enabledPlugins":{"chesterton@chesterton":true},"hooks":{"PostToolUse":[{"matcher":"Edit","hooks":[{"type":"command","command":"env REG_BIN=%s bash %s"}]}]}}' \
    "$REG" "$REPO_ROOT/integrations/claude/reg-hook.sh" > "$CLAUDE_CONFIG_DIR/settings.json"
doctor "$WORK/chook"
expect_eq "the plugin and a settings hook both on exits 1" "1" "$DOC_RC"
expect_pass "...a warn that records arrive twice" \
    has_line '^\[warn\] claude-hook: both the chesterton plugin and a settings hook deliver the records'
rm -f "$CLAUDE_CONFIG_DIR/settings.json"

echo "== claude-links: the links reg setup claude made still resolve? (TODO-0493) =="
# A dangling reg-hook.sh link makes every hook run fail in Claude; a dangling
# skill link makes the skill vanish. Both follow from uninstalling reg or moving
# a clone, and neither is reported anywhere else: claude-hook reads only REG_BIN.
mk_registry "$WORK/clinks"
doctor "$WORK/clinks"
expect_pass "nothing set up is info" has_line '^\[info\] claude-links: '
python3 -B "$REG_CLI" setup claude >/dev/null 2>&1
doctor "$WORK/clinks"
expect_pass "links that resolve are ok" has_line '^\[ok  \] claude-links: '
FAKE_TREE="$WORK/old-clone/skills/reg-curate-docs"
mkdir -p "$FAKE_TREE"
ln -sfn "$FAKE_TREE" "$CLAUDE_CONFIG_DIR/skills/reg-curate-docs"
rm -rf "$WORK/old-clone"
doctor "$WORK/clinks"
expect_eq "a dangling skill link exits 1" "1" "$DOC_RC"
expect_pass "...a warn" has_line '^\[warn\] claude-links: '
expect_pass "...naming the link" has_line "$CLAUDE_CONFIG_DIR/skills/reg-curate-docs"
expect_pass "...and the fix" has_line 'reg setup claude'
python3 -B "$REG_CLI" setup claude >/dev/null 2>&1
doctor "$WORK/clinks"
expect_pass "reg setup claude repairs it" has_line '^\[ok  \] claude-links: '
# A real file is someone else's (another installer may deploy a copy): not judged.
rm -f "$CLAUDE_CONFIG_DIR/reg-hook.sh"; printf '#!/bin/sh\n' > "$CLAUDE_CONFIG_DIR/reg-hook.sh"
doctor "$WORK/clinks"
expect_pass "a real file in place of the hook link is not a warning" has_line '^\[ok  \] claude-links: '
rm -rf "${CLAUDE_CONFIG_DIR:?}"/reg-hook.sh "${CLAUDE_CONFIG_DIR:?}"/skills "$CLAUDE_CONFIG_DIR/settings.json"

echo "== codex-hook: wired, its script there, and approved in Codex? (ADR-0504) =="
# Codex runs a hook only once it is approved in /hooks, and skips one that is
# not without a word in a non-interactive run -- so a wired, unapproved hook
# reads like a file no record governs. An approval is a table in config.toml
# keyed by the entry's POSITION: [hooks.state."<hooks.json>:<event>:<group>:<handler>"].
mk_registry "$WORK/xhook"
doctor "$WORK/xhook"
expect_pass "no hook is info" has_line '^\[info\] codex-hook: no Codex hook calls reg'
# Someone else's PostToolUse group first, so reg's lands at group 1, not 0.
mkdir -p "$CODEX_HOME"
printf '{"hooks":{"PostToolUse":[{"matcher":"^Bash$","hooks":[{"type":"command","command":"echo other"}]}]}}' \
    > "$CODEX_HOME/hooks.json"
python3 -B "$REG_CLI" setup codex >/dev/null 2>&1
approve() {  # approve <event label> <group> [extra line]: Codex's own trust table
    printf '[hooks.state."%s:%s:%s:0"]\ntrusted_hash = "sha256:0"\n%s\n' \
        "$CODEX_HOME/hooks.json" "$1" "$2" "${3-}" >> "$CODEX_HOME/config.toml"
}
fresh_config() { printf '[features]\nhooks = true\n\n[hooks.state]\n\n' > "$CODEX_HOME/config.toml"; }
fresh_config
doctor "$WORK/xhook"
expect_eq   "wired but never approved exits 1" "1" "$DOC_RC"
expect_pass "...a warn that Codex skips both entries" has_line '^\[warn\] codex-hook: Codex skips 2 of reg'
expect_pass "...and how to approve them" has_line '/hooks'
approve post_tool_use 0
approve user_prompt_submit 0
doctor "$WORK/xhook"
expect_pass "an approval at another entry's position is not reg's" \
    has_line '^\[warn\] codex-hook: Codex skips 1 of reg'
expect_pass "...naming the entry still unapproved" has_line 'PostToolUse, group 1'
approve post_tool_use 1
doctor "$WORK/xhook"
expect_eq   "approved at its own position exits 0" "0" "$DOC_RC"
expect_pass "...and is ok" has_line '^\[ok  \] codex-hook: the Codex hook is wired and approved'
fresh_config; approve post_tool_use 1; approve user_prompt_submit 0 'enabled = false'
doctor "$WORK/xhook"
expect_pass "an entry switched off in /hooks is a warn" has_line '^\[warn\] codex-hook: .*switched off'
fresh_config; approve post_tool_use 1; approve user_prompt_submit 0
doctor "$WORK/xhook"
expect_pass "...and back on, ok again" has_line '^\[ok  \] codex-hook: '
cp "$CODEX_HOME/hooks.json" "$WORK/codex-hooks.json"
sed -i "s|REG_BIN='[^']*'|REG_BIN='$WORK/gone/reg.py'|g" "$CODEX_HOME/hooks.json"
doctor "$WORK/xhook"
expect_eq   "wired to a reg that is gone exits 1" "1" "$DOC_RC"
expect_pass "...a warn naming the missing path" has_line "REG_BIN='$WORK/gone/reg.py'"
cp "$WORK/codex-hooks.json" "$CODEX_HOME/hooks.json"
# A quote left open: no shell can run it, so it must not pass for a command
# that names no script.
python3 - "$CODEX_HOME/hooks.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p))
for groups in d["hooks"].values():
    for g in groups:
        for h in g["hooks"]:
            if "reg-hook" in h["command"]:
                h["command"] = h["command"].rstrip("'")
json.dump(d, open(p, "w"))
PY
doctor "$WORK/xhook"
expect_pass "a command no shell can split is a warn" has_line "^\[warn\] codex-hook: "
expect_pass "...saying so" has_line "cannot be split"
cp "$WORK/codex-hooks.json" "$CODEX_HOME/hooks.json"
# A clone reg was linked from, since removed: the link is reg's, and dangles.
ln -sfn "$WORK/old-clone/integrations/claude/reg-hook.sh" "$CODEX_HOME/reg-hook.sh"
doctor "$WORK/xhook"
expect_pass "a hook script that is gone is a warn" has_line "^\[warn\] codex-hook: .*script"
expect_pass "...naming it" has_line "$CODEX_HOME/reg-hook.sh"
expect_pass "...and the fix" has_line 'reg setup codex'
python3 -B "$REG_CLI" setup codex >/dev/null 2>&1
doctor "$WORK/xhook"
expect_pass "reg setup codex repairs it" has_line '^\[ok  \] codex-hook: '
mv "$CODEX_HOME/config.toml" "$WORK/codex-config.toml"; mkdir "$CODEX_HOME/config.toml"
doctor "$WORK/xhook"
expect_pass "an unreadable config.toml is not read as unapproved" \
    has_line '^\[warn\] codex-hook: .*cannot tell'
rmdir "$CODEX_HOME/config.toml"; mv "$WORK/codex-config.toml" "$CODEX_HOME/config.toml"
# A repository's own .codex/hooks.json counts too; its approval lives in the
# user's config.toml, keyed by that file's path.
rm -rf "$CODEX_HOME"
python3 -B "$REG_CLI" setup codex --config-dir "$WORK/xhook/.codex" >/dev/null 2>&1
doctor "$WORK/xhook"
expect_pass "a project-local hooks.json is read" has_line '^\[warn\] codex-hook: Codex skips 2 of reg'
expect_pass "...and named" has_line "$WORK/xhook/.codex/hooks.json"
rm -rf "$WORK/xhook/.codex"

echo "== legacy-docs: facts kept beside the registry instead of in it? (TODO-0495) =="
# Two kinds of file. An ADR outside the registry -- what grill-with-docs writes,
# docs/adr/0001-slug.md, in any directory -- is drift one `reg import` clears:
# warn. A BACKLOG.md or NOTES.md may be the one legitimate document (deferred
# work with no code to anchor to), so it is info and never moves the exit code.
mk_registry "$WORK/legacy"
printf '# Readme\n' > "$WORK/legacy/README.md"
printf '# Glossary\n' > "$WORK/legacy/CONTEXT.md"
printf '# Log\n' > "$WORK/legacy/PROJECT-LOG.md"
doctor "$WORK/legacy"
expect_pass "the permanent documents are ok" has_line '^\[ok  \] legacy-docs: '
printf '# Backlog\n' > "$WORK/legacy/BACKLOG.md"
mkdir -p "$WORK/legacy/docs"; printf 'notes\n' > "$WORK/legacy/docs/notes.md"
doctor "$WORK/legacy"
expect_pass "a backlog and notes are info" has_line '^\[info\] legacy-docs: '
expect_eq   "...which never moves the exit code" "0" "$DOC_RC"
expect_pass "...naming the backlog" has_line 'BACKLOG.md'
expect_pass "...and a lower-case docs/notes.md" has_line 'docs/notes.md'
expect_pass "...and the skill that curates them" has_line 'reg-curate-docs'
mkdir -p "$WORK/legacy/src/ordering/docs/adr"
printf '# Orders are immutable\n\nOnce placed.\n' > "$WORK/legacy/src/ordering/docs/adr/0001-immutable.md"
doctor "$WORK/legacy"
expect_pass "an ADR file outside the registry is a warn" has_line '^\[warn\] legacy-docs: '
expect_eq   "...exits 1" "1" "$DOC_RC"
expect_pass "...naming its directory" has_line 'src/ordering/docs/adr'
expect_pass "...and the import that folds it in" has_line 'reg import src/ordering/docs/adr'
expect_pass "...still listing the backlog" has_line 'BACKLOG.md'
( cd "$WORK/legacy" && python3 -B "$REG_CLI" import src/ordering/docs/adr --remove-source >/dev/null 2>&1 )
rm -f "$WORK/legacy/BACKLOG.md" "$WORK/legacy/docs/notes.md"
doctor "$WORK/legacy"
expect_pass "reg import clears it" has_line '^\[ok  \] legacy-docs: '
# A skipped tree is outside every inspection boundary, this one included.
mkdir -p "$WORK/legacy/node_modules/pkg/docs/adr"
printf '# Theirs\n' > "$WORK/legacy/node_modules/pkg/docs/adr/0001-theirs.md"
doctor "$WORK/legacy"
expect_pass "an ADR under a skipped directory is not ours" has_line '^\[ok  \] legacy-docs: '

echo "== the report is the same seventeen checks every time =="

# A check that reports nothing is indistinguishable from a check that was
# dropped, so the SET is pinned, not just the count.
mk_registry "$WORK/slugs"
doctor "$WORK/slugs"
expect_eq "seventeen checks, always" "17" "$(check_count)"
SLUGS="$( cd "$WORK/slugs" && python3 -B "$REG_CLI" doctor --json 2>/dev/null \
    | python3 -c 'import json,sys; print(" ".join(c["check"] for c in json.load(sys.stdin)["checks"]))' )"
expect_eq "in a fixed order, under fixed slugs" \
    "config schema render verify budget langset hook-state tools gate claude-hook claude-links codex-hook agy-hook hermes-plugin pi-extension minimax-hook legacy-docs" "$SLUGS"

test_summary
