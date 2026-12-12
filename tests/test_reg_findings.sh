#!/usr/bin/env bash
# Description: `reg lint --json` and `reg scan --json` -- the two most
# automatable commands speak a contract rather than prose (TODO-0329).
#
# A CI job or dashboard reading the blocking gate or the advisory pass had to
# parse wording that was never promised. This suite pins the JSON shape, and
# the property that matters more than the shape: --json never changes the
# answer. The exit code is the report's, and -q / --summary-warnings do not
# thin out what the JSON carries.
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

R="$SANDBOX_ROOT/repo"
mkdir -p "$R/src"
printf '#!/usr/bin/env bash\nx=$(cat f 2>/dev/null)\ny=${Y:-1}\nz=${Z:-2}\n' > "$R/src/a.sh"
printf '#!/usr/bin/env bash\necho ok\n' > "$R/src/clean.sh"
reg() { python3 -B "$REG_CLI" --root "$R" "$@"; }
reg init >/dev/null 2>&1
printf 'allocate_from: local\n' >> "$R/.reg/config"
reg new --kind decision --title "Governs a" --affects src/a.sh --disposition accepted \
    --reason "kept" --reopen-when "never" >/dev/null 2>&1
# A warning (command-in-falsifier) and nothing blocking.
reg new --kind decision --title "Warns" --affects src/clean.sh --disposition accepted \
    --reason "kept" --reopen-when "grep -q x f" >/dev/null 2>&1
jq_() { python3 -c "import json,sys; d=json.load(sys.stdin); print($1)"; }

printf '\n=== lint --json ===\n'
OUT="$(reg lint --json 2>/dev/null)"; RC=$?
expect_eq "exit 0 with warnings only, like the report" "0" "$RC"
expect_eq "counts" "2 0 1" "$(jq_ 'd["records"], d["errors"], d["warnings"]' <<<"$OUT" | tr -d '(),')"
expect_eq "each finding carries rule, severity, path, line, message" \
    "command-in-falsifier warn line message" \
    "$(jq_ '" ".join([d["findings"][0]["rule"], d["findings"][0]["severity"]] + [k for k in ("line","message") if k in d["findings"][0]])' <<<"$OUT")"
expect_eq "-q does not thin the JSON" "1" "$(reg lint --json -q 2>/dev/null | jq_ 'len(d["findings"])')"
expect_eq "--summary-warnings does not either" "1" \
    "$(reg lint --json --summary-warnings 2>/dev/null | jq_ 'len(d["findings"])')"
reg lint --json --warnings-as-errors >/dev/null 2>&1; RC=$?
expect_eq "--warnings-as-errors still moves the exit code" "1" "$RC"
F="$(find "$R/docs" -name 'ADR-0001-*.md')"
cp "$F" "$SANDBOX_ROOT/keep"
printf '  - src/nowhere.sh\n' > "$SANDBOX_ROOT/add"
sed -i '/^  - src\/a.sh$/r '"$SANDBOX_ROOT/add" "$F"
OUT="$(reg lint --json 2>/dev/null)"; RC=$?
expect_eq "an error exits 1 under --json, as the gate does" "1" "$RC"
expect_eq "...and is in the JSON" "dangling-glob" \
    "$(jq_ '[f["rule"] for f in d["findings"] if f["severity"]=="error"][0]' <<<"$OUT")"
cp "$SANDBOX_ROOT/keep" "$F"
reg lint --json --self-test >/dev/null 2>&1; RC=$?
expect_eq "--json with --self-test is a usage error" "2" "$RC"
reg lint --json --write-baseline >/dev/null 2>&1; RC=$?
expect_eq "--json with --write-baseline is a usage error" "2" "$RC"
OUT="$(reg lint --json --budget)"
expect_eq "--budget --json lists over-budget fields (none here)" "400 0" \
    "$(jq_ 'd["budget"], len(d["over"])' <<<"$OUT" | tr -d '(),')"

printf '\n=== scan --json ===\n'
OUT="$(reg scan --json src 2>/dev/null)"; RC=$?
expect_eq "exits 0: scan never blocks" "0" "$RC"
expect_eq "every site, with path, line and rule" \
    "src/a.sh:2:swallow-stderr src/a.sh:3:unset-default src/a.sh:4:unset-default" \
    "$(jq_ '" ".join(":".join(map(str, (s["path"], s["line"], s["rule"]))) for s in d["sites"])' <<<"$OUT")"
expect_eq "counts by rule" "{'swallow-stderr': 1, 'unset-default': 2}" "$(jq_ 'd["by_rule"]' <<<"$OUT")"
expect_eq "scanned files" "2" "$(jq_ 'd["scanned"]' <<<"$OUT")"
expect_eq "a file some record governs is not ungoverned" "[]" "$(jq_ 'd["ungoverned_files"]' <<<"$OUT")"
expect_eq "no tools declared: the tool pass is null, not empty" "None" "$(jq_ 'd["tools"]' <<<"$OUT")"
expect_eq "-v is ignored" "3" "$(reg scan --json -v src 2>/dev/null | jq_ 'len(d["sites"])')"
reg scan --json --strict src >/dev/null 2>&1; RC=$?
expect_eq "--strict still gates under --json" "1" "$RC"
OUT="$(reg scan --json src/clean.sh 2>/dev/null)"
expect_eq "a clean file is an empty list, still JSON" "0 1" "$(jq_ 'len(d["sites"]), d["scanned"]' <<<"$OUT" | tr -d '(),')"

# TODO-0434: an advisory finding had no state between "present" and "fixed".
printf '\n=== lint acknowledgements ===\n'
ACKS="$R/.reg/lint-acks"
printf '# subject  rule  reason\nADR-0002 command-in-falsifier the grep is the claim here, kept deliberately\n' > "$ACKS"
OUT="$(reg lint 2>/dev/null)"; RC=$?
expect_eq "an acknowledged warning leaves a clean run" "0" "$RC"
expect_pass "...counted, and named where it was accepted" \
    grep -q 'no findings, 1 acknowledged (1 in .reg/lint-acks; --acknowledged lists them)' <<<"$OUT"
expect_pass "...not printed one by one" bash -c '! grep -q "^warn" <<<"$1"' _ "$OUT"
expect_pass "--acknowledged prints it with its reason" \
    bash -c 'grep -q "acknowledged: the grep is the claim here" <<<"$1"' _ "$(reg lint --acknowledged 2>/dev/null)"
reg lint --warnings-as-errors >/dev/null 2>&1; RC=$?
expect_eq "--warnings-as-errors does not fail on it" "0" "$RC"
expect_eq "--json keeps it, with the reason" "0|1|the grep is the claim here, kept deliberately" \
    "$(reg lint --json 2>/dev/null | jq_ '"|".join(map(str, (d["warnings"], d["acknowledged"], d["findings"][0]["acknowledged"])))')"
bad_ack() {  # bad_ack <line> -> the bad-ack message, or nothing
    printf '%s\n' "$1" > "$ACKS"
    reg lint 2>/dev/null | grep '^warn  bad-ack' | sed 's/.*lint-acks:[0-9]*: //'
}
expect_pass "no reason: acknowledges nothing, and says so" \
    bash -c '[[ "$1" == *"has no reason"* ]]' _ "$(bad_ack 'ADR-0002 command-in-falsifier')"
expect_pass "an error rule cannot be acknowledged" \
    bash -c '[[ "$1" == *"errors are fixed, never acknowledged"* ]]' _ "$(bad_ack 'ADR-0002 dangling-glob because')"
expect_pass "an unknown rule is named" \
    bash -c '[[ "$1" == *"not a lint rule"* ]]' _ "$(bad_ack 'ADR-0002 no-such-rule because')"
expect_pass "a budget field goes through the baseline instead" \
    bash -c '[[ "$1" == *"budget-baseline"* ]]' _ "$(bad_ack 'ADR-0002 field-too-long because')"
expect_pass "a line that matches nothing is stale" \
    bash -c '[[ "$1" == *"matches no current finding"* ]]' _ "$(bad_ack 'ADR-0001 command-in-falsifier because')"
printf 'ADR-0002 command-in-falsifier\n' > "$ACKS"
reg lint >/dev/null 2>&1; RC=$?
expect_eq "a bad ack is a warning, never a block" "0" "$RC"
expect_eq "...and the warning it failed to cover still prints" "1" \
    "$(reg lint 2>/dev/null | grep -c '^warn  command-in-falsifier')"
rm -f "$ACKS"

printf '\n=== scan --diff ===\n'
G=(-c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null)
git -C "$R" init -q -b main && git "${G[@]}" -C "$R" add -A && git "${G[@]}" -C "$R" commit -qm seed
printf 'w=$(cat g 2>/dev/null)\n' >> "$R/src/a.sh"
printf '#!/usr/bin/env bash\nv=${V:-3}\n' > "$R/src/new.sh"
OUT="$(reg scan --diff HEAD src 2>&1)"
expect_pass "only what the change added is reported, older sites counted" \
    grep -q '^reg scan: 2 new fallback-shaped site(s) since HEAD in 2 of 2 scanned file(s); 3 on lines HEAD already had, not shown.$' <<<"$OUT"
OUT="$(reg scan --diff HEAD --json src 2>/dev/null)"
expect_eq "the JSON has the new sites, an untracked file whole" "src/a.sh:5 src/new.sh:2" \
    "$(jq_ '" ".join(s["path"] + ":" + str(s["line"]) for s in d["sites"])' <<<"$OUT")"
expect_eq "...and the ref and the withheld count" "HEAD 3" "$(jq_ 'd["diff"]["ref"], d["diff"]["withheld"]' <<<"$OUT" | tr -d "(),'")"
git "${G[@]}" -C "$R" add -A && git "${G[@]}" -C "$R" commit -qm more
expect_eq "-q on a change that adds nothing says nothing" "" "$(reg scan -q --diff HEAD src 2>&1)"
OUT="$(reg scan --diff HEAD src 2>&1)"
expect_pass "...and without -q says the older ones are there" \
    grep -q 'no new fallback-shaped sites since HEAD in 0 scanned file(s)' <<<"$OUT"
reg scan --diff no-such-ref src >/dev/null 2>&1; RC=$?
expect_eq "a ref git cannot resolve is a usage error" "2" "$RC"
HOOK="$REPO_ROOT/hooks/pre-commit-reg-scan.sh"
printf 'u=${U:-4}\n' >> "$R/src/a.sh"
OUT="$(cd "$R" && REG_BIN="$REG" bash "$HOOK" src/a.sh 2>&1)"
expect_pass "the pre-commit hook reports this commit's site, not the file's" \
    grep -q '^reg scan: 1 new fallback-shaped site(s) since HEAD .*; 4 on lines HEAD already had' <<<"$OUT"
# Names git rewrites in a diff header, and a hunk line that looks like one.
printf 'echo ok\n' > "$R/src/a b.sh"; printf 'echo ok\n' > "$R/src/café.sh"
printf 'echo a\necho b\n' > "$R/src/two.sh"
git "${G[@]}" -C "$R" add -A && git "${G[@]}" -C "$R" commit -qm names
for f in "a b.sh" "café.sh"; do printf 'x=${X:-1}\n' >> "$R/src/$f"; done
printf 'echo a\n++ x\necho b\ny=${Y:-2}\n' > "$R/src/two.sh"   # two hunks
printf 'z=${Z:-3}\n' > "$R/src/new é.sh"
OUT="$(reg scan --diff HEAD src 2>&1)"
expect_pass "a space, a non-ASCII name, a '++ ' line and an untracked é: all new, all found" \
    grep -q '^reg scan: 4 new fallback-shaped site(s) since HEAD in 4 of 4 scanned' <<<"$OUT"
OUT="$(git -C "$R" config diff.mnemonicPrefix true && reg scan --diff HEAD src 2>&1)"
git -C "$R" config --unset diff.mnemonicPrefix
expect_pass "...and with diff.mnemonicPrefix set" \
    grep -q '^reg scan: 4 new fallback-shaped site(s) since HEAD in 4 of 4 scanned' <<<"$OUT"
git "${G[@]}" -C "$R" add -A && git "${G[@]}" -C "$R" commit -qm names2
if [[ $EUID -ne 0 ]]; then   # root reads a mode-000 file anyway
    chmod 000 "$R/.reg/config"
    OUT="$(reg scan src 2>&1)"; RC=$?
    chmod 644 "$R/.reg/config"
    expect_eq "an unreadable .reg/config does not crash scan" "0" "$RC"
    expect_pass "...which says what it could not read" grep -q 'cannot be read' <<<"$OUT"
    expect_fail "...with no traceback" grep -q 'Traceback' <<<"$OUT"
fi

# TODO-0435: the shipped langsets, read as shipped (no REG_LANGSETS_DIR).
printf '\n=== langsets: multi-line rules, Go, Rust, filename and shebang mapping ===\n'
L="$SANDBOX_ROOT/langs"
mkdir -p "$L/src"
reg_l() { python3 -B "$REG_CLI" --root "$L" "$@"; }
reg_l init >/dev/null 2>&1
sites() {  # sites <path...> -> "line:rule" per site, space-joined
    reg_l scan --json "$@" 2>/dev/null | jq_ '" ".join(str(s["line"]) + ":" + s["rule"] for s in d["sites"])'
}
cat > "$L/src/f.py" <<'PY'
try:
    load()
except OSError:
    # the file is optional
    pass
try: load()
except ValueError: pass
for x in xs:
    try:
        use(x)
    except KeyError:
        continue
def g():
    try:
        return load()
    except OSError:
        return None
    except ValueError:
        pass_through()
PY
expect_eq "formatted python: each handler once, on its except line, comments skipped" \
    "3:except-pass 7:except-pass 11:except-continue 16:except-return-default" "$(sites src/f.py)"
cat > "$L/src/m.go" <<'GO'
package m
func f(s string) error {
	n, _ := strconv.Atoi(s)
	for _, v := range xs {
		use(v)
	}
	_ = file.Close()
	if err != nil {
		return nil
	}
	if err != nil {
		return nil, err
	}
	return nil
}
GO
expect_eq "go: a discarded error, a blank assignment, an error returned as success" \
    "3:discard-error 7:blank-assign 8:err-return-success" "$(sites src/m.go)"
printf 'fn f() {\n    let n = s.parse().unwrap_or_default();\n    let _ = tx.send(1);\n    // let _ = ignored();\n}\n' > "$L/src/m.rs"
expect_eq "rust: a failure made a default, a result dropped; comments skipped" \
    "2:unwrap-or-default 3:let-underscore" "$(sites src/m.rs)"

printf 'FROM x\nRUN make 2>/dev/null || true\n' > "$L/Dockerfile"
printf '#!/usr/bin/env ruby\nputs(x || true)\n' > "$L/tool"
expect_eq "unmapped, a Dockerfile gets the fallback langset (python) and nothing matches" "" \
    "$(sites Dockerfile)"
printf 'langset_file:\n  - "Dockerfile*=shell"\n  - "bad/path=shell"\nlangset_shebang:\n  - "ruby=shell"\n' >> "$L/.reg/config"
expect_eq "langset_file maps a basename glob" "2:swallow-stderr 2:or-true" "$(sites Dockerfile)"
expect_eq "langset_shebang maps an interpreter" "2:or-true" "$(sites tool)"
expect_pass "a langset_file entry naming a path is refused, by name" \
    bash -c 'python3 -B "$1" --root "$2" scan Dockerfile 2>&1 >/dev/null | grep -q "langset_file: .bad/path=shell. is not"' _ "$REG" "$L"

test_summary
