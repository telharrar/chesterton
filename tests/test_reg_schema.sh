#!/usr/bin/env bash
# Description: `.reg/config` refuses what it cannot read, and never guesses.
#
# One theme, three keys. `.reg/config` is parsed on every prompt by the hook, and
# that made a case for tolerance -- a typo must not take retrieval down. The owner
# overruled it on 2026-09-18 for every key whose value is a NUMBER or a PATH: a
# value reg substitutes on the author's behalf is a setting that reverted with
# nobody told, and the symptom is output that looks exactly right. So the schema
# gate, the five retrieval budgets and `record_dirs` all refuse a value they
# cannot use. They share this suite because they share that argument; splitting
# them would mean three copies of one fixture and three places to weaken it.
#
# THE LINE THEY ALL DRAW IS THE SAME: an ABSENT key takes its default, which is
# the documented path for every registry that configures none of these. Only a
# key that is WRITTEN and unusable refuses. Each section below asserts both
# halves, because a refusal with no absent-key twin is one commit away from
# forcing a migration on every registry that predates the key.
#
# ## The record-schema gate: which registries `reg` agrees to read
#
# `reg` removed a kind once (ADR-0150 removed `format`), and a consumer pins a
# `reg-v*` tag while running whatever `reg` is on their PATH -- so two vintages
# reading one registry is the normal case, not the exotic one. Without a
# declared schema the symptom of that mismatch is `unknown kind 'format'`, which
# blames the record for the tool being old.
#
# Five states, and three of them must keep working. The gate earns its place
# only by refusing the cases it is for; a version that also refuses an absent
# key would force a migration on every registry that predates it, and a version
# that refuses an older registry would stop reg reading its own history. It
# refuses two: a declared schema HIGHER than this reg reads, and a declared
# value that is not a number at all -- an absent key is a compatibility path,
# an unreadable one is a question only its author can answer.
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

# A scratch registry with one valid record. Its own git root, so the upward
# search cannot reach this repository's config (tests/test_reg_paths.sh).
# $3, when given, is appended verbatim to .reg/config: that is how the budget
# sections below put the registry into the one state their assertion is about.
# It creates `docs/adr` because the config it writes DECLARES it, and since
# 2026-09-18 a declared directory that is not there is refused -- `adr_dir` on
# the same terms as `record_dirs`. This fixture used to omit it, which is how a
# refusal that belongs to one key would arrive in every assertion about the
# other; `reg init` has always created both.
mk_registry() {
    local dir="$1" schema_line="$2" extra="${3-}"
    rm -rf "$dir"; mkdir -p "$dir/.reg" "$dir/docs/registry" "$dir/docs/adr" "$dir/src"
    ( cd "$dir" && git init -q . )
    # The anchor has to resolve: lint BLOCKS on a glob matching no extant path,
    # so a fixture without this file fails for a reason that is not the gate.
    printf '#!/usr/bin/env bash\ntrue\n' > "$dir/src/a.sh"
    { [[ -n "$schema_line" ]] && printf '%s\n' "$schema_line"
      printf 'record_dirs:\n  - docs/registry\nadr_dir: docs/adr\nlangset: shell\n'
      [[ -n "$extra" ]] && printf '%s\n' "$extra"
      true
    } > "$dir/.reg/config"
    cat > "$dir/docs/registry/ASMP-0001-x.md" <<'EOF'
---
id: ASMP-0001
kind: assumption
title: A record the gate must still read
disposition: accepted
reason: Present so a refusal is distinguishable from an empty registry.
reopen_when: Never; this is a fixture.
affects:
  - src/a.sh
created: 2026-01-01
---
Body.
EOF
}

reads_ok() { ( cd "$1" && python3 -B "$REG_CLI" lint >/dev/null 2>&1 ); rc=$?; [[ $rc -eq 0 ]]; }

echo "== the three states that must keep working =="

mk_registry "$WORK/absent" ""
expect_pass "an absent schema key reads as the running reg's own schema" \
    reads_ok "$WORK/absent"

mk_registry "$WORK/equal" "schema: 1"
expect_pass "a registry declaring this reg's schema is read" \
    reads_ok "$WORK/equal"

mk_registry "$WORK/older" "schema: 0"
expect_pass "a registry declaring an OLDER schema is read, not refused" \
    reads_ok "$WORK/older"

echo "== the one state the gate exists for =="

mk_registry "$WORK/newer" "schema: 99"
expect_fail "a registry declaring a HIGHER schema is refused" \
    reads_ok "$WORK/newer"

# The refusal has to name both numbers, or it is the message it replaced.
out="$( cd "$WORK/newer" && python3 -B "$REG_CLI" lint 2>&1 )"
expect_pass "the refusal names the declared schema" \
    grep -q "declares record schema 99" <<<"$out"
expect_pass "the refusal names the schema this reg reads" \
    grep -q "reads schema" <<<"$out"
expect_pass "the refusal says what to do about it" \
    grep -qi "upgrade reg" <<<"$out"
# It must not read as a fault in the record, which is the whole point.
expect_fail "the refusal does not blame a record" \
    grep -qi "unknown kind" <<<"$out"

echo "== a malformed value is refused, not assumed =="

# This used to note the fault and carry on with SCHEMA_VERSION, and the
# assertions here pinned that. The owner overruled it on 2026-09-18: the key
# exists to say which schema the registry was WRITTEN against, so a reg that
# guesses that number on the author's behalf has answered its own question --
# and the note scrolled past above output that looked ordinary, which is how
# `reg doctor` came to print "record schema 1 matches this reg" over it. An
# ABSENT key is untouched and still reads as this reg's own, asserted above:
# saying nothing is not the same as saying something unreadable.
mk_registry "$WORK/junk" "schema: abc"
expect_fail "a non-integer schema is refused, never assumed" \
    reads_ok "$WORK/junk"
out="$( cd "$WORK/junk" && python3 -B "$REG_CLI" lint 2>&1 )"
expect_pass "the refusal quotes the value it could not read" \
    grep -q "'abc' is not an integer" <<<"$out"
# Both ways out, because a refusal naming only one of them reads as "you must
# now declare a schema" to every registry that deliberately declares none.
expect_pass "the refusal says what to write instead" \
    grep -q "write \`schema: $(python3 -c "
import sys; sys.path.insert(0, '$REPO_ROOT')
from reglib import store; print(store.SCHEMA_VERSION)")\`" <<<"$out"
expect_pass "the refusal also offers removing the key" \
    grep -q "remove the key" <<<"$out"
# The refusal must reach the CLI as a refusal, not as a traceback: `Config.load`
# raises a FrontmatterError, which every command already reports as one line.
expect_fail "it is a refusal, not an unhandled exception" \
    grep -q "Traceback (most recent call last)" <<<"$out"

echo "== a retrieval budget that is written and unreadable =="

# The five int-valued keys used to fall back to their default COMPLETELY
# silently -- no exception, and no `Config.notes` entry either, so `reg doctor`
# printed "parsed with every key understood" over the substitution. The cost was
# measured on this repository: `.reg/config` sets `hook_budget: 8000` under six
# lines of comment recording what justified doubling it from 4000. Type `8ooo`
# and the tuning was gone, retrieval quietly ran at half the configured budget,
# and nothing anywhere said so.
mk_registry "$WORK/budget" "" "hook_budget: 8ooo"
expect_fail "an unreadable hook_budget is refused, never reverted" \
    reads_ok "$WORK/budget"
out="$( cd "$WORK/budget" && python3 -B "$REG_CLI" lint 2>&1 )"
expect_pass "the refusal names the key"          grep -q "hook_budget:" <<<"$out"
expect_pass "and quotes the value it could not read" grep -q "'8ooo'" <<<"$out"
expect_pass "and says what a valid value looks like" \
    grep -q "is not a whole number" <<<"$out"
# Both ways out, for the same reason the schema refusal names both: a message
# offering only "write a number" reads as "this key is now mandatory".
expect_pass "the refusal also offers removing the key" \
    grep -q "remove the key" <<<"$out"
expect_fail "it is a refusal, not an unhandled exception" \
    grep -q "Traceback (most recent call last)" <<<"$out"

# ALL FIVE, asked as a property rather than for hook_budget alone. They share
# one helper, and a later edit that hands any one of them its own tolerant path
# is exactly the regression this catches -- `field_budget` governs a BLOCKING
# lint rule, so a silent revert there changes what a commit gate refuses.
for key in hook_budget field_budget hook_field_cap hook_min_per_file hook_max_paths; do
    mk_registry "$WORK/b-$key" "" "$key: notanumber"
    expect_fail "$key refuses a value that is not a whole number" \
        reads_ok "$WORK/b-$key"
done

# THE OTHER HALF, and the one that must never be collateral: a registry that
# writes none of these keys is the common case and takes every default.
mk_registry "$WORK/nobudget" ""
expect_pass "a registry that declares no budget at all still reads" \
    reads_ok "$WORK/nobudget"
expect_eq "and gets the shipped defaults" "4000 400 240 1 8" \
    "$( cd "$WORK/nobudget" && python3 -c "
import sys; sys.path.insert(0, '$REPO_ROOT')
from reglib import store
c = store.Config.load('.')
print(c.hook_budget, c.field_budget, c.hook_field_cap,
      c.hook_min_per_file, c.hook_max_paths)" )"
# `0` is a documented value -- it DISABLES the cap -- and is the one number a
# stricter reading would plausibly reject as falsy.
mk_registry "$WORK/zero" "" "hook_budget: 0"
expect_pass "hook_budget: 0 is a value, not a fault" reads_ok "$WORK/zero"

echo "== record_dirs names a directory that is not there =="

# `Store.load` SKIPS a record directory it cannot find, so a mistyped path used
# to report `0 record(s), no findings` at exit 0 -- a registry calling itself
# clean because reg never looked anywhere. The gate reads green and the records
# sit on disk unread.
mk_recorddir_registry() { # $1 dir, $2 the record_dirs entry to declare
    local dir="$1" declared="$2"
    rm -rf "$dir"; mkdir -p "$dir/.reg" "$dir/docs/registry" "$dir/docs/adr" "$dir/src"
    ( cd "$dir" && git init -q . )
    printf '#!/usr/bin/env bash\ntrue\n' > "$dir/src/a.sh"
    printf 'schema: 1\nrecord_dirs:\n  - %s\nadr_dir: docs/adr\nlangset: shell\n' \
        "$declared" > "$dir/.reg/config"
}

mk_recorddir_registry "$WORK/rdmissing" "docs/regsitry"
expect_fail "a declared record dir that is not on disk is refused" \
    reads_ok "$WORK/rdmissing"
out="$( cd "$WORK/rdmissing" && python3 -B "$REG_CLI" lint 2>&1 )"
expect_pass "the refusal names the key"        grep -q "record_dirs:" <<<"$out"
expect_pass "and names the missing path"       grep -q "'docs/regsitry'" <<<"$out"
expect_pass "and says it will not read elsewhere and call it clean" \
    grep -q "report the registry clean" <<<"$out"
expect_fail "it is a refusal, not an unhandled exception" \
    grep -q "Traceback (most recent call last)" <<<"$out"
# The failure it replaces, asserted as an absence: a green "no findings" over a
# directory that does not exist is what this refusal is for.
expect_fail "it no longer reports an empty registry over a missing directory" \
    grep -q "0 record(s), no findings" <<<"$out"

mk_recorddir_registry "$WORK/rdpresent" "docs/registry"
expect_pass "a declared record dir that IS on disk reads" reads_ok "$WORK/rdpresent"

# THE ABSENT-KEY HALF. A config with no `record_dirs:` takes `docs/registry`
# implicitly and is not making a claim about disk, so it is not refused -- and
# neither is a repository with no `.reg/config` at all, which never reaches the
# check. Refusing either would make `reg` unusable in a tree that simply has no
# records yet.
noclaim="$WORK/rdabsent"; rm -rf "$noclaim"; mkdir -p "$noclaim/.reg" "$noclaim/src"
( cd "$noclaim" && git init -q . )
printf '#!/usr/bin/env bash\ntrue\n' > "$noclaim/src/a.sh"
printf 'schema: 1\nlangset: shell\n' > "$noclaim/.reg/config"
expect_pass "a config that declares no record_dirs is not refused" reads_ok "$noclaim"
bare="$WORK/rdbare"; rm -rf "$bare"; mkdir -p "$bare/src"
( cd "$bare" && git init -q . )
printf '#!/usr/bin/env bash\ntrue\n' > "$bare/src/a.sh"
expect_pass "a repository with no .reg/config at all is not refused" reads_ok "$bare"

# `adr_dir` IS the parallel case, and since 2026-09-18 it is answered the same
# way. The failure is the same failure: `Store.load` skips a directory it
# cannot find, so a mistyped `adr_dir` loses every decision record exactly as
# a mistyped `record_dirs` lost every other kind, and the registry reports
# itself clean. What is NOT refused is the third case the old argument kept
# conflating with an absent key -- `adr_dir:` written empty, which is the
# supported way to run without one and names no directory to be wrong about.
mk_adrdir_registry() { # $1 dir, $2 the adr_dir value to declare, verbatim
    local dir="$1" declared="$2"
    rm -rf "$dir"; mkdir -p "$dir/.reg" "$dir/docs/registry" "$dir/src"
    ( cd "$dir" && git init -q . )
    printf '#!/usr/bin/env bash\ntrue\n' > "$dir/src/a.sh"
    printf 'schema: 1\nrecord_dirs:\n  - docs/registry\nadr_dir: %s\nlangset: shell\n' \
        "$declared" > "$dir/.reg/config"
}

mk_adrdir_registry "$WORK/admissing" "docs/adr"
expect_fail "a declared adr_dir that is not on disk is refused" \
    reads_ok "$WORK/admissing"
out="$( cd "$WORK/admissing" && python3 -B "$REG_CLI" lint 2>&1 )"
expect_pass "the refusal names the key"        grep -q "adr_dir:" <<<"$out"
expect_pass "and names the missing path"       grep -q "'docs/adr'" <<<"$out"
expect_pass "and says decisions are read from it" \
    grep -q "Decision records are read from the directory" <<<"$out"
expect_fail "it does not claim the RECORD dirs are wrong" \
    grep -q "record_dirs:" <<<"$out"
expect_fail "it is a refusal, not an unhandled exception" \
    grep -q "Traceback (most recent call last)" <<<"$out"
expect_fail "it no longer reports an empty registry over a missing directory" \
    grep -q "0 record(s), no findings" <<<"$out"

mk_adrdir_registry "$WORK/adpresent" "docs/adr"
mkdir -p "$WORK/adpresent/docs/adr"
expect_pass "a declared adr_dir that IS on disk reads" reads_ok "$WORK/adpresent"

# THE EMPTY-VALUE HALF. It is a written key, so `in meta` would refuse it; the
# test is on the VALUE, and an empty one names nothing. Decisions then land in
# record_dirs[0]. Spelled `''` and not bare, because that is what `reg init
# --adr-dir ''` writes and a bare `adr_dir:` before another key is a parse
# error in the header subset ("opens a list but has no items") -- which would
# make this assertion pass for a reason that is not the one it is about.
mk_adrdir_registry "$WORK/adempty" "''"
expect_pass "an adr_dir written empty is the supported 'no ADR directory'" \
    reads_ok "$WORK/adempty"
expect_fail "and it really has no adr_dir on disk" \
    test -d "$WORK/adempty/docs/adr"
# The same state reached the way a user reaches it, so the spelling above
# cannot drift away from what `init` writes.
INITEMPTY="$WORK/adinit"; rm -rf "$INITEMPTY"; mkdir -p "$INITEMPTY/src"
( cd "$INITEMPTY" && git init -q . )
printf '#!/usr/bin/env bash\ntrue\n' > "$INITEMPTY/src/a.sh"
python3 -B "$REG_CLI" --root "$INITEMPTY" init --adr-dir '' >/dev/null 2>&1
expect_pass "reg init --adr-dir '' writes a config that reads" reads_ok "$INITEMPTY"
expect_fail "and it created no ADR directory to declare" \
    test -d "$INITEMPTY/docs/adr"

# THE ABSENT-KEY HALF. No `adr_dir:` line at all takes the default and claims
# nothing about disk, so it is not refused -- the same rule as `record_dirs`.
adnone="$WORK/adabsent"; rm -rf "$adnone"; mkdir -p "$adnone/.reg" "$adnone/docs/registry" "$adnone/src"
( cd "$adnone" && git init -q . )
printf '#!/usr/bin/env bash\ntrue\n' > "$adnone/src/a.sh"
printf 'schema: 1\nrecord_dirs:\n  - docs/registry\nlangset: shell\n' > "$adnone/.reg/config"
expect_pass "a config that declares no adr_dir is not refused" reads_ok "$adnone"
expect_fail "and the default docs/adr is not on disk either" \
    test -d "$adnone/docs/adr"

# An EMPTY list is unreachable from a config file -- the header subset has no
# spelling for one -- so it is asked of Config directly. It still falls back,
# and the change is that it now SAYS so: `reg doctor` reads these notes, and a
# substituted record directory that nothing reports is the same invisible shape
# as a reverted budget.
empty_note="$( python3 -c "
import sys; sys.path.insert(0, '$REPO_ROOT')
from reglib import store
c = store.Config({'record_dirs': []})
print(' | '.join(c.record_dirs + c.notes))" )"
expect_pass "an empty record_dirs list still falls back to the default" \
    grep -q "docs/registry" <<<"$empty_note"
expect_pass "and the fallback is noted, not silent" \
    grep -q "record_dirs: the list is empty" <<<"$empty_note"

echo "== reg init declares the schema it writes =="

fresh="$WORK/fresh"; mkdir -p "$fresh"; ( cd "$fresh" && git init -q . )
( cd "$fresh" && python3 -B "$REG_CLI" init >/dev/null 2>&1 )
expect_pass "reg init writes a schema: line" \
    grep -qE '^schema: [0-9]+$' "$fresh/.reg/config"
expect_pass "and the config it wrote reads back" \
    reads_ok "$fresh"
# The ordering that makes the record_dirs refusal safe: `cmd_init` renders and
# writes `.reg/config` and only THEN creates `cfg.all_dirs`. It gets away with
# naming a directory that does not exist yet because it builds `Config(dict)`
# directly -- the check lives in `Config.load`, which reads a real repository's
# file. An init that started going through `load` would refuse to initialise
# anything, and this is where that would show.
expect_pass "reg init created the record directory it declared" \
    test -d "$fresh/docs/registry"
# The written number must be the one this reg reads, or init seeds a registry
# its own tool refuses.
declared="$(grep -E '^schema: ' "$fresh/.reg/config" | awk '{print $2}')"
supported="$(python3 -c "
import sys; sys.path.insert(0, '$REPO_ROOT')
from reglib import store; print(store.SCHEMA_VERSION)")"
expect_eq "init writes the schema this reg supports" "$supported" "$declared"

echo "== --version reports both identities =="

v="$(python3 -B "$REG_CLI" --version 2>&1)"
expect_pass "--version exits 0 despite the required subcommand" \
    python3 -B "$REG_CLI" --version
expect_pass "--version names the release" grep -qE 'reg [0-9]+\.[0-9]+\.[0-9]+' <<<"$v"
expect_pass "--version names the record schema" grep -q "record schema $supported" <<<"$v"

test_summary
