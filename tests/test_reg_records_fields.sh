#!/usr/bin/env bash
# Description: The reg CLI, continued from tests/test_reg_records_gate.sh:
# existence versus scannability, renumber, a langset registered in config, the
# field budget and its baseline, compact, the check field, and a record header
# a real YAML parser reads.
#
# One suite split in three so the parallel runner is not left waiting on it;
# the setup is shared through tests/_records_lib.sh.
set -uo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
# shellcheck source=./_records_lib.sh
source "$TEST_DIR/_records_lib.sh"

# ---------------------------------------------------------------------------
printf '\n=== existence is one question, scannability is another ===\n'
# `iter_repo_files` drops symlinks and files over 2 MiB because the marker scan
# must not open them. `dangling-glob` -- an ERROR rule, so the BLOCKING commit
# gate -- was reading that same list to answer a different question: is this
# path THERE. So a record anchored to a symlink (this repo's own `CLAUDE.md`,
# a tracked symlink to `AGENTS.md`) or to a file over 2 MiB failed the gate
# saying the path did not exist, and the only repair was to delete a correct
# anchor.
#
# The first two anchors are PATTERNS deliberately: a literal glob takes the
# `lexists` fast path and would pass even if the listing still dropped the
# file, so only a pattern can pin the listing itself. `CLAUDE.md` is left
# literal because that is the shape this repo actually carries, and it pins the
# other half -- that the fast path uses `lexists` rather than `exists`.
EXREPO="$(new_repo)"
: > "$EXREPO/src/real.py"
ln -s real.py "$EXREPO/src/linked.py"
printf '@reg 9999\n' > "$EXREPO/src/huge.csv"
truncate -s 3M "$EXREPO/src/huge.csv"
printf 'the file CLAUDE.md is a symlink to\n' > "$EXREPO/AGENTS.md"
ln -s AGENTS.md "$EXREPO/CLAUDE.md"
mk "$EXREPO" decision "The symlinked module is governed" accepted \
    --affects 'src/link*.py' >/dev/null
mk "$EXREPO" decision "The oversize table is governed" accepted \
    --affects 'src/huge*.csv' >/dev/null
mk "$EXREPO" decision "The agent brief is governed" accepted \
    --affects 'CLAUDE.md' >/dev/null
mk "$EXREPO" decision "The brief itself is governed" accepted \
    --affects 'AGENTS.md' >/dev/null
out="$(reg "$EXREPO" lint 2>&1)"
expect_pass "a record anchored to a symlinked file lints clean" \
    bash -c "! printf '%s' \"\$1\" | grep -q \"dangling-glob.*src/link\"" _ "$out"
expect_pass "a record anchored to a file over 2 MiB lints clean" \
    bash -c "! printf '%s' \"\$1\" | grep -q \"dangling-glob.*src/huge\"" _ "$out"
expect_pass "a record anchored to CLAUDE.md, a tracked symlink, lints clean" \
    bash -c "! printf '%s' \"\$1\" | grep -q \"dangling-glob.*CLAUDE.md\"" _ "$out"
expect_pass "so the whole repo lints clean" reg_q "$EXREPO" lint

# ... and clean is not the whole answer. Existence says the path is there;
# RETRIEVAL canonicalises, so `query --file CLAUDE.md` and the hook both
# realpath the link and then look for records anchored to `AGENTS.md`. An
# anchor on the link is therefore well formed, present, and listed for
# neither name. A WARNING because the anchor is not wrong, only spelled in
# the half retrieval cannot see -- an error here would put the blocking gate
# back on a path that exists, which is what the split above removed.
expect_pass "but a literal anchor on the symlink WARNS that retrieval will miss it" \
    bash -c "printf '%s' \"\$1\" | grep -q \"symlink-anchor.*'CLAUDE.md' is a symlink\"" _ "$out"
expect_pass "and the warning names the spelling retrieval resolves to" \
    bash -c "printf '%s' \"\$1\" | grep -q \"resolves it to 'AGENTS.md' -- anchor that\"" _ "$out"
# The control: the target-anchored record is the one retrieval DOES find, so
# it must draw no warning. Keyed on the glob rather than on the target name,
# which the warning above also prints.
expect_pass "while the record anchored to the target itself says nothing" \
    bash -c "! printf '%s' \"\$1\" | grep -q \"symlink-anchor.*'AGENTS.md' is a symlink\"" _ "$out"
# A pattern is out of scope on purpose: it is matched against the tree listing
# rather than resolved, so there is no single target to name -- and `src/link*.py`
# matches a symlink without being one.
expect_pass "and a PATTERN that happens to match a symlink is not warned about" \
    bash -c "! printf '%s' \"\$1\" | grep -q \"symlink-anchor.*src/link\"" _ "$out"
# The same gap one level up: a literal anchor through a symlinked DIRECTORY
# exists and retrieval realpaths it just the same, so the warning has to name
# the component that is the link and the spelling retrieval will look for.
ln -s src "$EXREPO/alias"
mk "$EXREPO" decision "The aliased module is governed" accepted \
    --affects 'alias/real.py' >/dev/null
out="$(reg "$EXREPO" lint 2>&1)"
expect_pass "a literal anchor THROUGH a symlinked directory warns too" \
    bash -c "printf '%s' \"\$1\" | grep -q \"symlink-anchor.*'alias/real.py' passes through symlink 'alias'\"" _ "$out"
expect_pass "and names the resolved spelling" \
    bash -c "printf '%s' \"\$1\" | grep -q \"resolves it to 'src/real.py' -- anchor that\"" _ "$out"

# The control, and the reason this is a split rather than a deletion: the marker
# scan must still refuse to OPEN the oversize file. `src/huge.csv` begins with a
# live `@reg 9999` marker naming no record, so a scan that reads it turns the
# blocking gate red -- which is the cost the size guard exists to avoid.
printf '# @reg 9999\n' >> "$EXREPO/src/other.py"
expect_fail "... while the same marker in an ordinary source file still errors" \
    reg_q "$EXREPO" lint

# The literal fast path has no behavioural twin to fall back on, so it is
# pinned directly: a glob with no metacharacter is a path, answered by one
# `lexists`, and it must hold with an EMPTY listing handed in. That is what
# keeps the check O(1) for the 538 of this repo's 550 affects globs that name a
# plain path -- and `lexists`, not `exists`, is what makes a symlink a hit.
expect_eq "a literal anchor is answered without consulting the listing" "True" \
    "$(reglib "from reglib import lint; print(lint._glob_hits_anything('$EXREPO', 'src/linked.py', []))")"
expect_eq "and a literal anchor that is not there still says so" "False" \
    "$(reglib "from reglib import lint; print(lint._glob_hits_anything('$EXREPO', 'src/gone.py', []))")"

# --- a glob that only matches once normalised is still an error -------------
#
# `./src/other.py` names a real file to a human and nothing to the matcher, so
# it reported "matches no extant path" -- indistinguishable from an anchor to a
# file that was deleted, and the two need opposite fixes. The finding now says
# which spelling to use.
SPELLREPO="$(new_repo)"
mk "$SPELLREPO" decision "Written with a leading dot slash" accepted \
    --affects './src/other.py' >/dev/null
out="$(reg "$SPELLREPO" lint 2>&1)"
expect_fail "a './'-prefixed anchor is still rejected" reg_q "$SPELLREPO" lint
expect_pass "and the finding names the spelling to write instead" \
    bash -c "printf '%s' \"\$1\" | grep -q \"write it as 'src/other.py'\"" _ "$out"
expect_pass "rather than claiming the path does not exist" \
    bash -c "! printf '%s' \"\$1\" | grep -q \"'./src/other.py' matches no extant path\"" _ "$out"

# --- a literal anchor must name a FILE, and may not leave the repository ----
#
# `lexists` alone answered "is something there", and a glob is matched against
# FILE paths: `affects: docs/adr` satisfied the blocking gate while
# `record_matches_path(['docs/adr'], 'docs/adr/a.md')` is False, so the record
# governed nothing and nothing said so. Under the files-only listing this
# replaced, that anchor was an error; it has to stay one.
DIRREPO="$(new_repo)"
mkdir -p "$DIRREPO/docs/guide"
printf 'a note\n' > "$DIRREPO/docs/guide/x.md"
printf 'not in the repo\n' > "$SANDBOX_ROOT/outside.txt"
mk "$DIRREPO" decision "Anchored at a directory" accepted \
    --affects 'docs/adr' >/dev/null
out="$(reg "$DIRREPO" lint 2>&1)"
expect_fail "a literal anchor naming a directory is rejected" reg_q "$DIRREPO" lint
expect_pass "and the finding says it is a directory, not that it is absent" \
    bash -c "printf '%s' \"\$1\" | grep -q \"dangling-glob.*'docs/adr' names a directory\"" _ "$out"
expect_pass "and the fix it offers is one that would govern files" \
    bash -c "printf '%s' \"\$1\" | grep -q \"write it as 'docs/adr/[*][*]'\"" _ "$out"

# The trailing-slash spelling normalises to the bare directory, so the hint
# from the section above would have advised a spelling just as inert as the one
# written. It must not.
DIRREPO2="$(new_repo)"
mk "$DIRREPO2" decision "Anchored at a directory with a slash" accepted \
    --affects 'docs/adr/' >/dev/null
out="$(reg "$DIRREPO2" lint 2>&1)"
expect_fail "the trailing-slash spelling of a directory is rejected too" \
    reg_q "$DIRREPO2" lint
expect_pass "and it is never advised to write the bare directory instead" \
    bash -c "! printf '%s' \"\$1\" | grep -q \"write it as 'docs/adr'\"" _ "$out"

# The root itself is the same shape, and the hint was self-defeating there:
# `.` normalises to `.`, so the advice read "write it as './**'" -- a spelling
# `_normalise_glob` strips back to `**` and the linter would reject for the
# `write it as` reason on the very next run. The hint goes through the same
# normalisation as the anchor it advises.
DIRREPO3="$(new_repo)"
mk "$DIRREPO3" decision "Anchored at the repository root" accepted \
    --affects '.' >/dev/null
out="$(reg "$DIRREPO3" lint 2>&1)"
expect_pass "the hint for the root anchor is a spelling the linter accepts" \
    bash -c "printf '%s' \"\$1\" | grep -q \"write it as '[*][*]'\"" _ "$out"

# An embedded `..` escapes as surely as a leading one, and the prefix test did
# not see it: `docs/../../outside.txt` resolves above the repo, where `lexists`
# answered True and the gate passed for a file this repository does not contain.
mk "$DIRREPO" decision "Anchored above the repository" accepted \
    --affects 'docs/../../outside.txt' >/dev/null
out="$(reg "$DIRREPO" lint 2>&1)"
expect_pass "a path with an embedded '..' cannot satisfy the gate" \
    bash -c "printf '%s' \"\$1\" | grep -q \"'docs/../../outside.txt' matches no extant path\"" _ "$out"
expect_pass "the target it escapes to really is there, so the refusal is the guard" \
    test -f "$SANDBOX_ROOT/outside.txt"

# The control for both: an ordinary literal file anchor, nested, still passes --
# or the two refusals above would be satisfied by a rule that rejects every
# literal.
mk "$DIRREPO" decision "Anchored at a file in a subdirectory" accepted \
    --affects 'docs/guide/x.md' >/dev/null
out="$(reg "$DIRREPO" lint 2>&1)"
expect_pass "a nested literal file anchor is still a hit" \
    bash -c "! printf '%s' \"\$1\" | grep -q \"dangling-glob.*docs/guide/x.md\"" _ "$out"

# The control: a glob that matches nothing under ANY spelling keeps the plain
# reason, or the assertion above would pass on a linter that offers the hint to
# everyone.
mk "$SPELLREPO" decision "Anchored at a path that is gone" accepted \
    --affects 'src/deleted.py' >/dev/null
out="$(reg "$SPELLREPO" lint 2>&1)"
expect_pass "a genuinely absent path is still reported as absent" \
    bash -c "printf '%s' \"\$1\" | grep -q \"'src/deleted.py' matches no extant path\"" _ "$out"

# ---------------------------------------------------------------------------
printf '\n=== renumber: the number moves, the citations follow ===\n'
RN="$SANDBOX_ROOT/renumber"; mkdir -p "$RN/src"
python3 -B "$REG_CLI" --root "$RN" init >/dev/null 2>&1
rn() { python3 -B "$REG_CLI" --root "$RN" "$@"; }
printf 'x = 1  # @reg 0001\ny = 2  # @reg FLBK-0001\n' > "$RN/src/a.py"
printf 'See FLBK-0001 for the reason.\n' > "$RN/NOTES.txt"
rn new --kind fallback --title 'first' --disposition unreviewed --affects 'src/a.py' >/dev/null 2>&1
rn new --kind fallback --title 'second, cites the first' --disposition unreviewed \
    --affects 'src/a.py' >/dev/null 2>&1
second="$(ls "$RN"/docs/registry/FLBK-0002-*.md)"
printf '\nThis one leans on FLBK-0001.\n' >> "$second"
first="$(ls "$RN"/docs/registry/FLBK-0001-*.md)"

expect_fail "a taken number is refused" rn renumber "${first#"$RN"/}" 2
expect_fail "an unknown record path is refused" rn renumber docs/registry/FLBK-0009-nope.md 7
out="$(rn renumber "${first#"$RN"/}" 7; echo "rc=$?")"
expect_pass "renumber moves 0001 to 0007" grep -q 'rc=0' <<<"$out"
expect_pass "the old file is gone"        test ! -e "$first"
expect_pass "the new file exists"         test -e "$RN/docs/registry/FLBK-0007-first.md"
expect_pass "the id line moved"           grep -q '^id: FLBK-0007$' "$RN/docs/registry/FLBK-0007-first.md"
expect_pass "the citing record follows"   grep -q 'leans on FLBK-0007' "$second"
expect_pass "the prefixed marker follows" grep -q '@reg FLBK-0007' "$RN/src/a.py"
expect_pass "the bare marker follows"     grep -q '@reg FLBK-0007' <(sed -n 1p "$RN/src/a.py")
expect_pass "loose prose is NOT rewritten by default" grep -q 'FLBK-0001' "$RN/NOTES.txt"
expect_pass "...but it is reported, with its line" grep -q 'NOTES.txt:1' <<<"$out"
printf 'See FLBK-0007 for the reason.\n' > "$RN/NOTES.txt"
# A second NAME for bytes already in the walk. `atomic_write_text` ends in
# `os.replace`, which replaces the LINK -- so a rewrite through one de-links the
# file. `ALIAS`, not `alias`: the walk sorts filenames, and a name sorting AFTER
# its target would read bytes the target's own pass had already fixed, so the
# fixture would pass without the guard it exists to prove.
ln -s NOTES.txt "$RN/ALIAS.txt"
out="$(rn renumber docs/registry/FLBK-0007-first.md 8 --rewrite everywhere; echo "rc=$?")"
expect_pass "--rewrite everywhere follows into prose" grep -q 'rc=0' <<<"$out"
expect_pass "prose now cites the new id" grep -q 'FLBK-0008' "$RN/NOTES.txt"
expect_pass "a symlink is still a symlink" test -L "$RN/ALIAS.txt"
expect_pass "the symlinked second name is neither rewritten nor reported" \
    bash -c '! grep -q ALIAS.txt <<<"$1"' _ "$out"
expect_pass "lint is clean after renumbering" rn lint -q

# A rendered rules file is NOT prose. `reg render` regenerates it from the
# records and its filename spells the id, which no rewrite can change -- so
# renumber leaves it whole, counts it, and points at `reg render`. Before this
# it rewrote the body and left the filename, producing a file whose content and
# name disagreed and which the next render overwrote anyway.
# `render_targets` is appended LAST: the config's tail is a commented block, and
# the header parser refuses a duplicate key, so this has to be a key the
# template does not already write.
printf 'render_targets:\n  - cursor\n' >> "$RN/.reg/config"
rn render >/dev/null 2>&1
rendered="$RN/.cursor/rules/reg-FLBK-0008.mdc"
expect_pass "the fixture rendered a rules file" test -f "$rendered"
out="$(rn renumber docs/registry/FLBK-0008-first.md 9 --rewrite everywhere; echo "rc=$?")"
expect_pass "renumber still succeeds with rendered files present" grep -q 'rc=0' <<<"$out"
expect_pass "the rendered file is left for reg render" grep -q 'FLBK-0008' "$rendered"
expect_pass "it is neither rewritten nor reported as prose" \
    bash -c '! grep -q "mentions FLBK-0008, not rewritten: .cursor" <<<"$1"' _ "$out"
expect_pass "the count says so"       grep -q 'rendered rules file(s) skipped' <<<"$out"
expect_pass "and points at reg render" grep -q 'reg render' <<<"$out"
expect_fail "render --check now reports it stale" rn render --check
rn render >/dev/null 2>&1
expect_pass "reg render settles it"   rn render --check
expect_pass "lint is clean after the rendered renumber" rn lint -q

# The ambiguous case: two records hold one number. Only the named file may
# move; no citation can be attributed, so none is touched and all are listed.
cp "$RN/docs/registry/FLBK-0002-second-cites-the-first.md" "$RN/docs/registry/FLBK-0002-twin.md"
expect_fail "lint sees the planted duplicate" rn lint -q
expect_pass "renumbering one twin succeeds" rn renumber docs/registry/FLBK-0002-twin.md 3
expect_pass "the other twin is untouched"   grep -q '^id: FLBK-0002$' "$RN/docs/registry/FLBK-0002-second-cites-the-first.md"
expect_pass "lint is clean again"           rn lint -q

# ---------------------------------------------------------------------------
printf '\n=== a langset registered in config, not code ===\n'
# The shipped langsets are python, shell and javascript. A repository whose code
# is Go, Rust or R could only ever be scanned by editing reg's own source, which
# is not an option a consumer has -- so `langset_ext` and `langset_comment`
# register one from `.reg/config`, and its rules live in
# `.reg/langsets/<name>.conf` with no shipped twin to overlay.
LR="$SANDBOX_ROOT/langset-config"; mkdir -p "$LR/src" "$LR/.reg/langsets"
python3 -B "$REG_CLI" --root "$LR" init >/dev/null 2>&1
printf 'toy-foo\tfoo\ta foo is a fallback in toy\n' > "$LR/.reg/langsets/toy.conf"
printf 'foo here\n;; foo in a comment\nbar\n' > "$LR/src/a.toy"
# `-v`, because a plain `scan` prints the summary and the per-rule table only:
# the `<path>:<line>:` lines every grep below reads exist under --verbose alone,
# and without it these assertions would be about the wrong output.
lr_scan() { (cd "$LR" && python3 -B "$REG_CLI" --root "$LR" scan -v 2>&1); }
export -f lr_scan
export LR REG
expect_fail "an unregistered extension is not scanned" bash -c "lr_scan | grep -q 'src/a.toy'"
# langset_ext LAST, so the malformed item appended below lands in it: the
# header subset refuses a duplicate key, so the key cannot be written twice.
printf 'langset_comment:\n  - "toy=;;"\nlangset_ext:\n  - ".toy=toy"\n' >> "$LR/.reg/config"
expect_pass "a registered extension is scanned"  bash -c "lr_scan | grep -q 'src/a.toy:1'"
expect_fail "its comment opener is honoured"     bash -c "lr_scan | grep -q 'src/a.toy:2'"
expect_fail "a repo-local langset with no shipped twin is not an error" \
    bash -c "lr_scan | grep -q 'cannot read langset'"
printf '  - "nonsense"\n' >> "$LR/.reg/config"
expect_pass "a malformed entry is noted"         bash -c "lr_scan | grep -q \"langset_ext: 'nonsense'\""
# Once, not once per scanned file: the note is a fact about the config, and one
# repeated per file is how a real diagnostic becomes the thing people scroll past.
expect_eq "...and noted exactly once" "1" "$(lr_scan | grep -c "langset_ext: 'nonsense'")"
expect_pass "...and the scan still runs"         bash -c "lr_scan | grep -q 'src/a.toy:1'"
expect_pass "lint is unaffected"                 python3 -B "$REG_CLI" --root "$LR" lint -q

# The write side. `Config.dump()` is round-trip checked and RAISES, so a key it
# emits in a spelling its own parser refuses takes `reg init` down rather than
# one record -- and the key ORDER is load-bearing too: extending a list by
# appending `  - x` to the file is a documented move, and it lands in whichever
# list is last, which must stay marker_exclude -- the last of the keys `init`
# itself writes, which is the config this fixture has.
langset_config_roundtrips() {
    python3 -B -c '
import os, re, sys
sys.path.insert(0, sys.argv[1])
from reglib import store
cfg = store.Config.load(sys.argv[2])
text = cfg.dump()
keys = [m.group(1) for m in re.finditer(r"(?m)^([A-Za-z_]+):", text)]
assert keys[-1] == "marker_exclude", keys
assert keys.index("langset_ext") < keys.index("scan_exclude"), keys
assert keys.index("langset_comment") < keys.index("scan_exclude"), keys
dest = sys.argv[3]
os.makedirs(os.path.join(dest, ".reg"), exist_ok=True)
# The record directories the dumped config NAMES, made before it is read back.
# `Config.load` refuses a declared `record_dirs` entry that is not on disk
# (a mistyped path used to read as "0 record(s), no findings" at exit 0), and
# this round-trip writes a real repository config into an empty scratch tree.
# Creating them is what makes the destination a repository the config could
# describe; without it this asserts the refusal, not the serialisation.
for d in store.Config.load(sys.argv[2]).all_dirs:
    os.makedirs(os.path.join(dest, d), exist_ok=True)
with open(os.path.join(dest, ".reg", "config"), "w") as fh:
    fh.write(text)
back = store.Config.load(dest)
assert back.langset_ext == cfg.langset_ext, (back.langset_ext, cfg.langset_ext)
assert back.langset_comment == cfg.langset_comment, (back.langset_comment, cfg.langset_comment)
' "$REPO_ROOT" "$LR" "$SANDBOX_ROOT/langset-rt"
}
expect_pass "dump() round-trips both keys, before scan_exclude" \
    langset_config_roundtrips

# ---------------------------------------------------------------------------
printf '\n=== budget ratchet: new over-budget fields block, grandfathered ones warn ===\n'
BR="$(new_repo)"
LONG="$(printf 'x%.0s' $(seq 1 401))"
mk "$BR" fallback "Budget fixture" accepted --affects src/other.py \
    --reason "$LONG" --reopen-when "never" >/dev/null 2>&1
expect_fail "an over-budget field with no baseline is an error" reg_q "$BR" lint
expect_pass "the error is field-too-long-new and names the field" \
    bash -c 'python3 "$1" --root "$2" lint 2>&1 | grep -q "error field-too-long-new .*reason is 401 chars"' _ "$REG" "$BR"
expect_pass "the summary line counts it as new" \
    bash -c 'python3 "$1" --root "$2" lint 2>&1 | grep -q "^1 field(s) over budget: 0 grandfathered, 1 new; worst FLBK-0001 reason 401/400$"' _ "$REG" "$BR"
expect_pass "--budget lists it with its overage and exits 0" \
    bash -c 'out=$(python3 "$1" --root "$2" lint --budget) && grep -q "^+1 FLBK-0001 reason 401/400 docs/registry/" <<<"$out"' _ "$REG" "$BR"
printf '# grandfathered on 2026-09-12\nFLBK-0001 reason\n' > "$BR/.reg/budget-baseline"
expect_pass "a baselined field is a warning again" reg_q "$BR" lint
# Acknowledged by the baseline, so counted in one line rather than printed on
# every run (TODO-0434); --acknowledged still shows it, with where it was accepted.
expect_pass "and it is the old field-too-long warning, acknowledged" \
    bash -c 'python3 "$1" --root "$2" lint --acknowledged 2>&1 | grep -q "^warn  field-too-long "' _ "$REG" "$BR"
expect_pass "which the plain report counts instead of printing" \
    bash -c 'o=$(python3 "$1" --root "$2" lint 2>&1); ! grep -q "^warn  field-too-long " <<<"$o" && grep -q "1 acknowledged (1 grandfathered in .reg/budget-baseline" <<<"$o"' _ "$REG" "$BR"
expect_pass "the summary line counts it as grandfathered" \
    bash -c 'python3 "$1" --root "$2" lint 2>&1 | grep -q "^1 field(s) over budget: 1 grandfathered, 0 new;"' _ "$REG" "$BR"
sed -i 's/^reason: .*/reason: short now/' "$BR"/docs/registry/FLBK-0001-*.md
expect_pass "a baseline entry whose field shrank is a stale-baseline warning" \
    bash -c 'python3 "$1" --root "$2" lint 2>&1 | grep -q "^warn  stale-baseline .*\.reg/budget-baseline: FLBK-0001 reason is within budget now.*reg lint --write-baseline"' _ "$REG" "$BR"
expect_pass "no summary line when nothing is over budget" \
    bash -c '! python3 "$1" --root "$2" lint 2>&1 | grep -q "over budget:"' _ "$REG" "$BR"

printf '\n=== budget baseline: --write-baseline only shrinks ===\n'
expect_pass "--write-baseline prunes the stale entry" reg_q "$BR" lint --write-baseline
expect_pass "the pruned file has no entries left" \
    bash -c '! grep -qv "^#" "$1/.reg/budget-baseline"' _ "$BR"
mk "$BR" fallback "Second budget fixture" accepted --affects src/loaders.py \
    --reason "$LONG" --reopen-when "never" >/dev/null 2>&1
expect_pass "--write-baseline refuses to add and says what it would have added" \
    bash -c 'out=$(python3 "$1" --root "$2" lint --write-baseline 2>&1); grep -q "would have added 1 entr.*--accept-new.*FLBK-0002 reason" <<<"$out"' _ "$REG" "$BR"
expect_fail "lint still errors after a refused write" reg_q "$BR" lint
expect_pass "--accept-new adds it and names it" \
    bash -c 'python3 "$1" --root "$2" lint --write-baseline --accept-new 2>&1 | grep -q "accepted FLBK-0002 reason"' _ "$REG" "$BR"
expect_pass "lint is clean of errors afterwards" reg_q "$BR" lint
expect_eq "the baseline holds exactly one entry" "FLBK-0002 reason" "$(grep -v '^#' "$BR/.reg/budget-baseline")"

# `field_budget: 0` turns the rule off, and off has to mean SILENT.
#
# The zero budget empties `over_budget` while the baseline is still on disk, so
# without a guard the difference is the WHOLE baseline -- 115 `stale-baseline`
# warnings on this repository, every one of them telling the reader to run
# `--write-baseline`, which with a zero budget prunes to nothing and deletes the
# grandfathering. Turning the budget back on would then make all 115 blocking
# errors. Disabling a rule must not be able to destroy the state that rule needs.
printf 'field_budget: 0\n' >> "$BR/.reg/config"
expect_pass "a disabled budget emits no stale-baseline for the entries it stopped consulting" \
    bash -c '! python3 "$1" --root "$2" lint 2>&1 | grep -q "stale-baseline"' _ "$REG" "$BR"
# The body budget is still on, so the rewrite runs -- and keeps every entry of
# the budget that is off rather than pruning it.
reg_q "$BR" lint --write-baseline
expect_eq "--write-baseline on a disabled field budget keeps its entries" "FLBK-0002 reason" \
    "$(grep -v '^#' "$BR/.reg/budget-baseline")"
printf 'body_budget: 0\n' >> "$BR/.reg/config"
expect_fail "--write-baseline refuses when both budgets are disabled" \
    reg_q "$BR" lint --write-baseline
expect_eq "and the baseline it refused to prune is untouched" "FLBK-0002 reason" \
    "$(grep -v '^#' "$BR/.reg/budget-baseline")"

# ---------------------------------------------------------------------------
# `reg compact` is the MECHANICAL fallback behind the ratchet's error message,
# and these pin the two halves of that word. It never invents a shorter form --
# deciding what the actionable sentence IS would be a language task, and this is
# stdlib-only code running in a pre-commit hook -- so the field becomes its own
# first sentence and the argument moves into the body verbatim, where nothing is
# lost. The cases that matter are the ones where mechanical is not enough: a
# field with no sentence boundary is REPORTED and left alone rather than
# truncated, because a half-sentence in the field is worse than an honest
# over-budget warning, and a second run must not staple a second copy of the
# same text into the body.
printf '\n=== compact: the field keeps its first sentence, the body keeps the argument ===\n'
CP="$(new_repo)"
LONGR="First sentence stands alone. $(printf 'y%.0s' $(seq 1 380)) tail."
mk "$CP" fallback "Compact fixture" accepted --affects src/other.py \
    --reason "$LONGR" --reopen-when "never" >/dev/null 2>&1
expect_pass "compact without --apply lists the worklist and changes nothing" \
    bash -c 'out=$(python3 "$1" --root "$2" compact FLBK-0001) && grep -q "FLBK-0001 reason .*/400 -> \"First sentence stands alone.\"" <<<"$out" && grep -q "^reason: First sentence stands alone\. y" "$2"/docs/registry/FLBK-0001-*.md' _ "$REG" "$CP"
expect_pass "compact --apply shortens the field" reg_q "$CP" compact FLBK-0001 --apply
expect_pass "the field is now its first sentence" \
    bash -c 'grep -q "^reason: First sentence stands alone\.$" "$1"/docs/registry/FLBK-0001-*.md' _ "$CP"
expect_pass "the body carries the full text under a heading" \
    bash -c 'grep -q "^## reason, in full$" "$1"/docs/registry/FLBK-0001-*.md && grep -q "tail\.$" "$1"/docs/registry/FLBK-0001-*.md' _ "$CP"
expect_pass "lint is clean after compact" reg_q "$CP" lint
expect_pass "compact --apply is idempotent" \
    bash -c 'python3 "$1" --root "$2" compact FLBK-0001 --apply >/dev/null 2>&1; [[ $(grep -c "^## reason, in full$" "$2"/docs/registry/FLBK-0001-*.md) -eq 1 ]]' _ "$REG" "$CP"
# Compacted once, then rewritten by hand and still over budget. The heading
# guard used to gate only the BODY append while the field was truncated
# regardless, so the new prose was dropped on the floor: the body still held the
# OLD full text and the new text existed nowhere. `compact` must leave a record
# lint-clean or untouched, never shorter and poorer.
NEWR="Second sentence rules now. $(printf 'w%.0s' $(seq 1 380)) end."
sed -i "s|^reason: .*|reason: $NEWR|" "$CP"/docs/registry/FLBK-0001-*.md
expect_pass "a field rewritten since an earlier compact is refused, not truncated" \
    bash -c 'out=$(python3 "$1" --root "$2" compact FLBK-0001 --apply 2>&1); grep -q "FLBK-0001 reason: compacted before and rewritten since" <<<"$out" && grep -q "^reason: Second sentence rules now\. w" "$2"/docs/registry/FLBK-0001-*.md && [[ $(grep -c "^## reason, in full$" "$2"/docs/registry/FLBK-0001-*.md) -eq 1 ]]' _ "$REG" "$CP"
expect_pass "and the body still carries the text from the first compact" \
    bash -c 'grep -q "^First sentence stands alone\. y" "$1"/docs/registry/FLBK-0001-*.md' _ "$CP"
LONG1="$(printf 'z%.0s' $(seq 1 410)) one sentence with no boundary"
mk "$CP" fallback "Unsplittable fixture" accepted --affects src/loaders.py \
    --reason "$LONG1" --reopen-when "never" >/dev/null 2>&1
expect_pass "a field whose first sentence is itself over budget is reported, not touched" \
    bash -c 'out=$(python3 "$1" --root "$2" compact --all --apply 2>&1); grep -q "FLBK-0002 reason: first sentence is 4[0-9][0-9] chars, still over 400; not applied" <<<"$out" && grep -q "^reason: zzz" "$2"/docs/registry/FLBK-0002-*.md' _ "$REG" "$CP"
expect_fail "compact with neither ids nor --all is a usage error" reg_q "$CP" compact
expect_fail "an unknown id is a usage error" reg_q "$CP" compact FLBK-9999
# `plan` ignores `ids` entirely when `--all` is set, so the combination used to
# validate the named id and then rewrite every over-budget field in the tree.
expect_fail "ids and --all together are a usage error" reg_q "$CP" compact FLBK-0001 --all


# ---------------------------------------------------------------------------
printf '\n=== check: a command has its own field; the hook never shows it ===\n'
# `reopen_when` is prose the hook injects on every prompt that touches an
# anchored file; `check` is the command that decides the same question and is
# run only by a person invoking `reg verify`. Splitting them is what stops the
# retrieval budget paying for shell text nobody can execute from a prompt.
CK="$(new_repo)"
mk "$CK" decision "Has a check" accepted --affects src/other.py \
    --reason "kept" --reopen-when "The count moves." --check "test 1 -eq 2" >/dev/null 2>&1
CKF="$(ls "$CK"/docs/adr/ADR-*.md | head -1)"
expect_pass "check is written after reopen_when" \
    bash -c 'awk "/^reopen_when:/{r=NR} /^check:/{c=NR} END{exit !(r && c && c==r+1)}" "$1"' _ "$CKF"
OUT="$(python3 -B "$REG_CLI" --root "$CK" show ADR-0001 2>&1)"
expect_pass "show prints the check" bash -c '[[ "$1" == *"check: test 1 -eq 2"* ]]' _ "$OUT"
# `--compact` is the retrieval-shaped rendering: the same `_render_record`
# branch the hook and `reg render` use. Full mode (below, and `show`) prints the
# check; this one must not, or the split buys nothing.
OUT="$(python3 -B "$REG_CLI" --root "$CK" query --file src/other.py --compact 2>&1)"
expect_pass "query's compact output does not print the check" bash -c '[[ "$1" != *"test 1 -eq 2"* ]]' _ "$OUT"
OUT="$(python3 -B "$REG_CLI" --root "$CK" query --file src/other.py 2>&1)"
expect_pass "query's full output does print it" bash -c '[[ "$1" == *"check: test 1 -eq 2"* ]]' _ "$OUT"
OUT="$(python3 -B "$REG_CLI" --root "$CK" query --file src/other.py --json 2>&1)"
expect_pass "--json carries the check" bash -c '[[ "$1" == *"\"check\": \"test 1 -eq 2\""* ]]' _ "$OUT"
# A check is CODE, so it is not scanned for citations at all: an id inside a
# grep pattern is a literal to match, never a pointer to follow.
mk "$CK" decision "Token in a check is not a citation" accepted --affects src/other.py \
    --reason "kept" --reopen-when "Prose." --check "grep -c ADR-0999 f" >/dev/null 2>&1
expect_pass "an id inside a check is not a dangling citation" reg_q "$CK" lint
mk "$CK" decision "Command in the falsifier" accepted --affects src/other.py \
    --reason "kept" --reopen-when "grep -q x f" >/dev/null 2>&1
OUT="$(python3 -B "$REG_CLI" --root "$CK" lint 2>&1)"
expect_pass "a reopen_when that starts with a command word warns command-in-falsifier" \
    bash -c '[[ "$1" == *"command-in-falsifier"* ]]' _ "$OUT"
expect_pass "and it is a warning, not an error" reg_q "$CK" lint
mk "$CK" decision "Marker in the falsifier" accepted --affects src/other.py \
    --reason "kept" --reopen-when "The count moves. Check with: wc -l f" >/dev/null 2>&1
OUT="$(python3 -B "$REG_CLI" --root "$CK" lint 2>&1)"
expect_eq "the Check with: marker warns too" "2" "$(grep -c 'command-in-falsifier' <<<"$OUT")"
# Case-INSENSITIVELY, and the two shapes below are the ones a case-sensitive
# match missed on this repository: eight records that the migration would have
# skipped and the rule would then never mention again. A smaller count is not
# the same as a smaller problem when the residue is invisible.
mk "$CK" decision "Lowercase marker in the falsifier" accepted --affects src/other.py \
    --reason "kept" --reopen-when "The count moves. check with: wc -l f" >/dev/null 2>&1
mk "$CK" decision "Parenthesised marker in the falsifier" accepted --affects src/other.py \
    --reason "kept" --reopen-when "A fourth format shows up (check: reg import -n), or none does." >/dev/null 2>&1
OUT="$(python3 -B "$REG_CLI" --root "$CK" lint 2>&1)"
expect_eq "a lowercase marker warns, in either shape" "4" "$(grep -c 'command-in-falsifier' <<<"$OUT")"
# The head word stays case-SENSITIVE: `Find`, `Test` and `Stat` open ordinary
# English sentences, and lowercasing the head would report every one of them.
mk "$CK" decision "Sentence opening with a command word" accepted --affects src/other.py \
    --reason "kept" --reopen-when "Find a second consumer of the panel." >/dev/null 2>&1
OUT="$(python3 -B "$REG_CLI" --root "$CK" lint 2>&1)"
expect_eq "a capitalised English sentence is not a command" "4" "$(grep -c 'command-in-falsifier' <<<"$OUT")"
# `reg` is a command word AND the subject of every record about this tool
# (TODO-0308): as a head word it counts only when what follows looks like
# arguments -- a flag, a placeholder, a path, a pipe, or nothing at all.
mk "$CK" decision "Claim about reg" accepted --affects src/other.py \
    --reason "kept" --reopen-when "reg new stops allocating from refs." >/dev/null 2>&1
OUT="$(python3 -B "$REG_CLI" --root "$CK" lint 2>&1)"
expect_eq "a claim whose subject is reg is not a command" "4" "$(grep -c 'command-in-falsifier' <<<"$OUT")"
mk "$CK" decision "Reg command" accepted --affects src/other.py \
    --reason "kept" --reopen-when "reg import docs/adr --dry-run" >/dev/null 2>&1
OUT="$(python3 -B "$REG_CLI" --root "$CK" lint 2>&1)"
expect_eq "reg followed by arguments still is" "5" "$(grep -c 'command-in-falsifier' <<<"$OUT")"
# A reopen_when made ONLY of quote characters strips to the empty string, and
# the head-word test took `[0]` of its empty split: IndexError, raised out of
# `reg lint` -- the BLOCKING pre-commit gate. A malformed record has to be a
# FINDING, never a traceback; a gate that dies cannot report the record that
# killed it, and it stops reporting every other record in the same run.
mk "$CK" decision "Falsifier is a lone quote" accepted --affects src/other.py \
    --reason "kept" --reopen-when '"' >/dev/null 2>&1
OUT="$(python3 -B "$REG_CLI" --root "$CK" lint 2>&1)"; RC=$?
expect_pass "a reopen_when of only quote characters lints without a traceback" \
    bash -c '[[ "$1" != *"Traceback"* && "$1" != *"IndexError"* && ( $2 -eq 0 || $2 -eq 1 ) ]]' _ "$OUT" "$RC"
expect_eq "and it is not read as a command" "5" "$(grep -c 'command-in-falsifier' <<<"$OUT")"
LONGCK="$(printf 'x%.0s' $(seq 1 401))"
mk "$CK" decision "Long check" accepted --affects src/other.py \
    --reason "kept" --reopen-when "Prose." --check "$LONGCK" >/dev/null 2>&1
OUT="$(python3 -B "$REG_CLI" --root "$CK" lint 2>&1)"
expect_pass "a check over the field budget warns long-check and names a script" \
    bash -c '[[ "$1" == *"long-check"* && "$1" == *".reg/checks/"* ]]' _ "$OUT"
expect_pass "and a check is not a field-too-long" bash -c '[[ "$1" != *"field-too-long"* ]]' _ "$OUT"
expect_pass "self-test still proves every rule can fail" reg_q "$CK" lint --self-test
# The converse of command-in-falsifier (TODO-0316): a check written as a
# sentence. Bash does not reliably fail it with 127 -- the head is a real
# command and the sentence its arguments, so a usage error's exit 1 reads HOLDS.
PC="$(new_repo)"
mk "$PC" decision "Prose check" accepted --affects src/other.py \
    --reason "kept" --reopen-when "Prose." --check "bash x.sh --list and compare the rows." >/dev/null 2>&1
mk "$PC" decision "Placeholder check" accepted --affects src/other.py \
    --reason "kept" --reopen-when "Prose." --check "reg tool capture <name> reporting the cause" >/dev/null 2>&1
mk "$PC" decision "Quoted placeholder" accepted --affects src/other.py \
    --reason "kept" --reopen-when "Prose." --check "grep -q '<title>' f" >/dev/null 2>&1
mk "$PC" decision "Here-string" accepted --affects src/other.py \
    --reason "kept" --reopen-when "Prose." --check 'grep -q x <<<"$out"' >/dev/null 2>&1
OUT="$(python3 -B "$REG_CLI" --root "$PC" lint 2>&1)"
expect_eq "a sentence and an unquoted <placeholder> warn prose-in-check; a quoted one and <<< do not" \
    "2" "$(grep -c 'prose-in-check' <<<"$OUT")"
expect_pass "and it is a warning, not an error" reg_q "$PC" lint

# ---------------------------------------------------------------------------
printf '\n=== the header is readable by a real YAML parser ===\n'
# ADR-0149's gate is a ROUND TRIP THROUGH THIS PARSER, and that is the right
# property -- but self-consistency was the whole guarantee. Records are
# advertised as plain Markdown in git, so the moment a second reader exists
# (`yq`, a GitHub Action, a docs site, a reimplementation) reg's agreement with
# itself stops being the question.
#
# Measured against PyYAML 6.0.3 on 2026-09-17: a title beginning `- ` was
# emitted bare and PyYAML refused the file outright (ScannerError: sequence
# entries are not allowed here), while reg read it back fine and lint reported
# clean. `null`, `true`, `yes` and friends opened but came back as None/bool,
# which is worse because it is silent.
#
# Pinned as EXPECTED RENDERINGS rather than by importing a YAML library: reg is
# stdlib-only by contract and so are its suites (test_model_manifest.sh stubs
# for the same reason). Every expectation below was checked against PyYAML on
# the date above.
#
# Numbers and dates are deliberately NOT quoted. `created: 2026-09-17` read as
# a date by an external consumer is correct, and quoting it would rewrite the
# created line of every record to buy nothing. Asserted, so the exclusion is a
# decision rather than an oversight.
# One repository for every shape, NOT a fresh one per title: the lint
# assertion at the end has to see all of them. Each call returns the `title:`
# line of the record it just wrote, located from `reg new`'s own stdout
# (`FLBK-0001  docs/registry/...md`) rather than by globbing, which would match
# every earlier record too.
YML="$(new_repo)"
yml_title() {  # yml_title <title> -- prints the rendered `title:` line
    local out rel
    out="$(python3 -B "$REG_CLI" --root "$YML" new --kind fallback --title "$1" \
             --disposition accepted --affects 'src/loaders.py' \
             --reason 'r' --reopen-when 'w' 2>/dev/null)" || return 1
    rel="$(printf '%s\n' "$out" | head -1 | awk '{print $2}')"
    grep -h '^title:' "$YML/$rel"
}

# Values a real YAML parser REFUSES when they are emitted bare.
expect_eq "a leading '- ' is quoted"   'title: "- a title that looks like a list item"' \
    "$(yml_title '- a title that looks like a list item')"
expect_eq "a leading '? ' is quoted"   'title: "? a title that looks like a complex key"' \
    "$(yml_title '? a title that looks like a complex key')"

# A bare indicator ALONE, which is what `_YAML_BARE_INDICATORS` exists for and
# the only clause that reaches `-` and `?` here: `-` is not in `_YAML_SIGILS`,
# and `value[:2]` of a one-character value is that character, never `"- "`.
# Measured with PyYAML 6.0.3 on 2026-09-17: `title: -`, `title: ?` and
# `title: :` are each a ScannerError, and the quoted forms all read back as the
# one-character string.
#
# Pinned because deleting the constant is otherwise INVISIBLE to this suite --
# with `or value in _YAML_BARE_INDICATORS` removed, `-` and `?` render bare
# again and every other assertion in this file still passes. A constant whose
# removal no test can see is the ADR-0147 defect exactly.
expect_eq "a bare '-' alone is quoted"  'title: "-"'  "$(yml_title '-')"
expect_eq "a bare '?' alone is quoted"  'title: "?"'  "$(yml_title '?')"
# `:` is DOUBLE-covered -- the older `value.endswith(":")` clause already
# catches it, so it sits in the set for symmetry rather than for reach.
# Asserted anyway, because an edit to that older clause would otherwise uncover
# it with nothing to notice.
expect_eq "a bare ':' alone is quoted"  'title: ":"'  "$(yml_title ':')"

# Values a real YAML parser silently RETYPES.
expect_eq "'null' is quoted"  'title: "null"'  "$(yml_title 'null')"
expect_eq "'NULL' is quoted"  'title: "NULL"'  "$(yml_title 'NULL')"
expect_eq "'~' is quoted"     'title: "~"'     "$(yml_title '~')"
expect_eq "'true' is quoted"  'title: "true"'  "$(yml_title 'true')"
expect_eq "'no' is quoted"    'title: "no"'    "$(yml_title 'no')"
expect_eq "'off' is quoted"   'title: "off"'   "$(yml_title 'off')"

# The exclusions, asserted so they stay deliberate -- this is the half a later
# reader is most likely to "fix". Each shape below RETYPES under PyYAML 6.0.3
# and is still emitted bare on purpose (measured 2026-09-17): `123` comes back
# as int 123, `2026-09-17` as a datetime.date, `1:30` as int 90 -- YAML 1.1
# reads a colon-separated number as sexagesimal.
#
# The rule is field-BLIND, so the cost is not confined to `created:`: a TITLE of
# `123` reads as a number to an external consumer too, and that is the accepted
# price rather than a claim it is harmless. Quoting numbers would rewrite the
# created line of every record, so the trade is made once, here, and a reader
# who wants it the other way has to delete an assertion to get there.
expect_eq "a number is NOT quoted (an external reader gets int 123)" \
    'title: 123' "$(yml_title '123')"
expect_eq "a date is NOT quoted -- this is the reading 'created:' relies on" \
    'title: 2026-09-17' "$(yml_title '2026-09-17')"
expect_eq "a sexagesimal is NOT quoted either (YAML 1.1 reads 1:30 as 90)" \
    'title: 1:30' "$(yml_title '1:30')"
expect_eq "a leading '-' with no space is NOT quoted (a plain scalar in YAML)" \
    'title: -inline-flag semantics are kept as written' \
    "$(yml_title '-inline-flag semantics are kept as written')"
expect_eq "'y' is NOT quoted (PyYAML resolves no single-letter bool)" \
    'title: y' "$(yml_title 'y')"

# Nothing that already rendered bare may start being quoted: the fix is pure
# prevention and must land with no reformatting diff. Measured 2026-09-17 by
# re-rendering every live record with the committed encoder and with this one:
# 284 records, 0 rendered differently. 284 counts the whole registry -- both
# record directories -- as it stood BEFORE ADR-0306 was added, so `reg lint`
# reporting 285 is the same measurement plus this change's own record.
# `frontmatter.py` and ADR-0306 carry that same 284; update all three or none.
expect_eq "an ordinary title is untouched" \
    'title: config falls back to defaults when the file is unreadable' \
    "$(yml_title 'config falls back to defaults when the file is unreadable')"
expect_eq "a title with an internal colon is quoted as before" \
    'title: "config: falls back when unreadable"' \
    "$(yml_title 'config: falls back when unreadable')"

# The round-trip gate is what actually guarantees the write, and it still does.
# This is why every shape above went into ONE repository: lint here reads all
# eighteen records back, so a quoting rule that produced text `_unquote` refuses
# fails here rather than passing on an empty registry.
expect_eq "all eighteen shapes were written" \
    "18" "$(find "$YML/docs/registry" -name 'FLBK-*.md' | wc -l)"
expect_pass "every newly-quoted shape still round-trips through reg's parser" \
    reg_q "$YML" lint
expect_pass "self-test still proves every lint rule can fail" \
    reg_q "$YML" lint --self-test

# ---------------------------------------------------------------------------
printf '\n=== body budget: long bodies are named, grandfathered ones counted ===\n'
BB="$(new_repo)"
WORDS300="$(printf 'word %.0s' $(seq 1 300))"
mk "$BB" fallback "Long body" accepted --affects src/other.py \
    --reason "short" --reopen-when "never" --body "$WORDS300" >/dev/null 2>&1
bb_lint() { python3 "$REG" --root "$BB" lint "$@" 2>&1; }
expect_pass "a 300-word body is body-too-long-new, a warning" \
    bash -c 'o=$(python3 "$1" --root "$2" lint 2>&1); rc=$?; [[ $rc -eq 0 ]] && grep -q "^warn  body-too-long-new .*300 words, over the 250-word" <<<"$o"' _ "$REG" "$BB"
expect_pass "--write-baseline --accept-new grandfathers it as <id> body" \
    bash -c 'python3 "$1" --root "$2" lint --write-baseline --accept-new >/dev/null 2>&1 && grep -qx "FLBK-0001 body" "$2/.reg/budget-baseline"' _ "$REG" "$BB"
expect_pass "... after which it is counted as acknowledged, not printed" \
    bash -c 'o=$(python3 "$1" --root "$2" lint 2>&1); ! grep -q "body-too-long" <<<"$o" && grep -q "acknowledged" <<<"$o"' _ "$REG" "$BB"
expect_pass "... and --acknowledged shows it as body-too-long" \
    grep -q '^warn  body-too-long ' <<<"$(bb_lint --acknowledged)"
sed -i '/^word word/c\Short now.' "$BB"/docs/registry/FLBK-0001-*.md
expect_pass "a body that shrank makes its entry stale-baseline" \
    grep -q 'stale-baseline .*FLBK-0001 body' <<<"$(bb_lint)"

BF="$(new_repo)"
FENCED="$(printf 'word %.0s' $(seq 1 100))"$'\n\n```\n'"$(printf 'code %.0s' $(seq 1 200))"$'\n```\n'
mk "$BF" fallback "Fenced body" accepted --affects src/other.py \
    --reason "short" --reopen-when "never" --body "$FENCED" >/dev/null 2>&1
expect_pass "words inside a fenced block do not count" \
    bash -c '! python3 "$1" --root "$2" lint 2>&1 | grep -q body-too-long' _ "$REG" "$BF"

BN="$(new_repo)"
NESTED="$(printf 'word %.0s' $(seq 1 100))"$'\n\n````\n```\n'"$(printf 'code %.0s' $(seq 1 200))"$'\n```\n````\n'
mk "$BN" fallback "Nested fence" accepted --affects src/other.py \
    --reason "short" --reopen-when "never" --body "$NESTED" >/dev/null 2>&1
expect_pass "a shorter fence inside a longer one does not close it" \
    bash -c '! python3 "$1" --root "$2" lint 2>&1 | grep -q body-too-long' _ "$REG" "$BN"

BU="$(new_repo)"
UNCLOSED="$(printf 'word %.0s' $(seq 1 100))"$'\n\n```\n'"$(printf 'word %.0s' $(seq 1 200))"
mk "$BU" fallback "Unclosed fence" accepted --affects src/other.py \
    --reason "short" --reopen-when "never" --body "$UNCLOSED" >/dev/null 2>&1
expect_pass "an unclosed fence does not hide the words after it" \
    bash -c 'python3 "$1" --root "$2" lint 2>&1 | grep -q body-too-long-new' _ "$REG" "$BU"

expect_pass "the baseline header describes body entries too" grep -q '^#.*body' "$BB/.reg/budget-baseline"

printf 'body_budget: 0\n' >> "$BB/.reg/config"
mk "$BB" fallback "Another long body" accepted --affects src/other.py \
    --reason "short" --reopen-when "never" --body "$WORDS300" >/dev/null 2>&1
expect_pass "body_budget: 0 turns the rule off, stale entries included" \
    bash -c '! python3 "$1" --root "$2" lint 2>&1 | grep -q "body"' _ "$REG" "$BB"
sed -i 's/^body_budget: 0$/body_budget: abc/' "$BB/.reg/config"
expect_fail "an unreadable body_budget is refused, never defaulted" reg_q "$BB" lint

test_summary
