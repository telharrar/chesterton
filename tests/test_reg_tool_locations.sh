#!/usr/bin/env bash
# Description: Tests for where a declared tool lives and where its version comes
# from -- column 2 of .reg/tools as a location (ADR-0496), typed version
# sources in version_cmd (ADR-0497), and the order of captures whose versions
# are not numeric (ADR-0498).
#
# Every conda environment here is a directory with a conda-meta/ in a sandbox
# HOME: nothing reads the operator's own conda, and nothing runs conda at all.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"

REG="$REPO_ROOT/reg.py"
LIB="$REPO_ROOT"
[[ -f "$REG" ]] || { printf 'missing: %s\n' "$REG"; exit 1; }

# One parent directory, removed as a unit (ADR-0236).
SANDBOX_ROOT="$(mktemp -d)"
cleanup() {
    rm -rf "$SANDBOX_ROOT"
    return 0
}
trap cleanup EXIT

# The operator's conda must be invisible: a real ~/.conda/environments.txt or
# CONDA_EXE would add environments every assertion below counts.
export HOME="$SANDBOX_ROOT/home"
mkdir -p "$HOME"
unset CONDA_EXE MAMBA_ROOT_PREFIX CONDA_ENVS_PATH CONDA_ENVS_DIRS CONDA_PREFIX
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE

REPO_TEMPLATE="$SANDBOX_ROOT/.template"
mkdir -p "$REPO_TEMPLATE"
python3 -B "$REG_CLI" --root "$REPO_TEMPLATE" init >/dev/null 2>&1

new_repo() {
    local d
    d="$(mktemp -d "$SANDBOX_ROOT/repo.XXXXXX")"
    mkdir -p "$d/src" "$d/bin"
    cp -a "$REPO_TEMPLATE/." "$d/"
    printf '%s' "$d"
}

reg() { local d="$1"; shift; python3 -B "$REG_CLI" --root "$d" "$@"; }
reg_q() { local d="$1"; shift; python3 -B "$REG_CLI" --root "$d" "$@" >/dev/null 2>&1; }

# A fake tool answering `--version` and `--help` and exiting 1 on anything else.
fake_tool() {  # fake_tool <dir holding bin/> <name> <version banner> <help text>
    local f="$1/bin/$2"
    mkdir -p "$1/bin"
    {
        printf '#!/usr/bin/env bash\ncase "$1" in\n'
        printf '  --version) printf "%%s\\n" %q ;;\n' "$3"
        printf '  --help)    printf "%%s\\n" %q ;;\n' "$4"
        printf '  *)         exit 1 ;;\nesac\n'
    } > "$f"
    chmod +x "$f"
}

# A tool with no version flag at all: --help answers, anything else exits 1.
versionless_tool() {  # versionless_tool <dir holding bin/> <name> <help text>
    local f="$1/bin/$2"
    mkdir -p "$1/bin"
    printf '#!/usr/bin/env bash\n[ "$1" = --help ] && { printf "%%s\\n" %q; exit 0; }\nexit 1\n' "$3" > "$f"
    chmod +x "$f"
}

# A conda environment, as reg sees one: a directory holding conda-meta/.
make_env() {  # make_env <envs dir> <env name> -> prints the prefix
    mkdir -p "$1/$2/conda-meta" "$1/$2/bin"
    printf '%s' "$1/$2"
}

conda_record() {  # conda_record <prefix> <package> <version>
    printf '{"name": "%s", "version": "%s", "build": "0"}\n' "$2" "$3" \
        > "$1/conda-meta/$2-$3-0.json"
}

# Point PATH at exactly the directories named, then the original PATH.
_ORIGINAL_PATH="$PATH"
use_path() {
    local p="" d
    for d in "$@"; do p="$p$d:"; done
    export PATH="$p$_ORIGINAL_PATH"
}

# A conda root as CONDA_EXE names it: <root>/bin/conda, with envs under it.
CONDA_ROOT="$SANDBOX_ROOT/miniconda"
mkdir -p "$CONDA_ROOT/bin" "$CONDA_ROOT/conda-meta" "$CONDA_ROOT/envs"
printf '#!/bin/sh\nexit 99\n' > "$CONDA_ROOT/bin/conda"
chmod +x "$CONDA_ROOT/bin/conda"
export CONDA_EXE="$CONDA_ROOT/bin/conda"

printf '\n=== column 2 is the location, and every old value still means PATH ===\n'

D="$(new_repo)"
# A manifest as 0.4.6 wrote it, every legacy column-2 value present.
cat > "$D/.reg/tools" <<'EOF'
# name	policy	version_cmd	subcommands	version_re	help_cmd	note
curl	any	--version	-	-	--help all
dssp	unversioned	-	-	-	-	no version; flags stable	since 4.0
jq	any	--version
legacy	pin	-V	a,b	v([0-9.]+)	-	pinned once
EOF
OLD_ROWS="$(grep -v '^#' "$D/.reg/tools")"
expect_pass "an old manifest loads with no error" \
    bash -c 'test -z "$(python3 -B "$1" --root "$2" tool list 2>&1 >/dev/null)"' _ "$REG" "$D"
expect_eq "... and keeps every legacy column-2 value as written" \
    "any unversioned any pin" \
    "$(for t in curl dssp jq legacy; do reg "$D" tool list --field location "$t"; done | tr '\n' ' ' | sed 's/ $//')"
reg_q "$D" tool add newtool
expect_eq "a rewrite leaves every old row byte-identical" \
    "$OLD_ROWS" "$(grep -v '^#' "$D/.reg/tools" | grep -v '^newtool')"
expect_pass "... names column 2 'location' in the header it writes" \
    grep -qP '^# name\tlocation\tversion_cmd\t' "$D/.reg/tools"
expect_pass "... and writes a new tool's column 2 as 'any'" \
    grep -qP '^newtool\tany\t--version$' "$D/.reg/tools"
printf 'dashed\t-\t--version\n' >> "$D/.reg/tools"
expect_eq "a '-' in column 2 reads as the default, as it always did" \
    "any" "$(reg "$D" tool list --field location dashed 2>/dev/null)"
fake_tool "$D" pinned "pinned 1.4.2" "Usage: pinned"
printf 'pinned\tpin\t--version\n' >> "$D/.reg/tools"
expect_eq "a legacy value resolves on PATH" \
    "1.4.2" "$(PATH="$D/bin:$PATH" reg "$D" tool probe pinned 2>/dev/null)"

# ADR-0457: a value that is not a location is refused, never guessed at.
printf 'vend\tvendored\t--version\n' >> "$D/.reg/tools"
ERR="$(reg "$D" tool list 2>&1 >/dev/null)"
expect_pass "a column-2 value that is no location is reported" \
    grep -q "vendored" <<<"$ERR"
expect_fail "... and the line is skipped, not declared" \
    reg_q "$D" tool list --field name vend
expect_fail "... and lint blocks on it, as on any unreadable line (ADR-0456)" \
    reg_q "$D" lint
sed -i '/^vend\t/d' "$D/.reg/tools"

for bad in "conda:" "conda:a/b" "repo:" "repo:/abs/bin" "repo:../outside" "repo:a/../../x" "sh:/bin" "elsewhere"; do
    printf 'bad\t%s\t--version\n' "$bad" >> "$D/.reg/tools"
    expect_fail "location '$bad' is refused at read" reg_q "$D" tool list --field name bad
    sed -i '/^bad\t/d' "$D/.reg/tools"
done

printf '\n=== tool add --location sets it, and refuses what read would refuse ===\n'

D="$(new_repo)"
expect_pass "tool add --location conda:<env> is accepted" \
    reg_q "$D" tool add envtool --location conda:work
expect_pass "... and lands in column 2" grep -qP '^envtool\tconda:work\t--version$' "$D/.reg/tools"
expect_eq "... and tool list --field location reads it back" \
    "conda:work" "$(reg "$D" tool list --field location envtool)"
expect_pass "tool list shows a declared location" \
    bash -c 'python3 -B "$1" --root "$2" tool list | grep "^envtool" | grep -q "location:conda:work"' _ "$REG" "$D"
expect_pass "tool add --location on a declared tool updates only that column" \
    bash -c 'python3 -B "$1" --root "$2" tool add envtool --location repo:tools/x | grep -q "location"' _ "$REG" "$D"
expect_pass "... to the new value" grep -qP '^envtool\trepo:tools/x\t--version$' "$D/.reg/tools"
BEFORE="$(cat "$D/.reg/tools")"
(cd "$D" && python3 -B "$REG_CLI" tool add envtool --location repo:../up >/dev/null 2>&1); RC=$?
expect_eq "tool add --location repo:../up is a usage error" "2" "$RC"
expect_eq "... and writes nothing" "$BEFORE" "$(cat "$D/.reg/tools")"
(cd "$D" && python3 -B "$REG_CLI" tool add other --location somewhere >/dev/null 2>&1); RC=$?
expect_eq "tool add --location with an unknown form is a usage error" "2" "$RC"

printf '\n=== a declared location wins over PATH, and never falls back to it ===\n'

D="$(new_repo)"
ENVS="$CONDA_ROOT/envs"
A="$(make_env "$ENVS" envA)"
B="$(make_env "$ENVS" envB)"
fake_tool "$A" dup "dup 1.0.0" "Usage: dup [--old]"
fake_tool "$B" dup "dup 2.0.0" "Usage: dup [--old] [--new]"
use_path "$A/bin" "$B/bin"
reg_q "$D" tool add dup
expect_eq "undeclared location: PATH order decides, as before" \
    "1.0.0" "$(reg "$D" tool probe dup 2>/dev/null)"
reg_q "$D" tool add dup --location conda:envB
expect_eq "conda:envB: the second environment's copy is probed although PATH lists envA first" \
    "2.0.0" "$(reg "$D" tool probe dup 2>/dev/null)"
fake_tool "$CONDA_ROOT" basetool "basetool 3.1.4" "Usage: basetool"
reg_q "$D" tool add basetool --location conda:base
expect_eq "conda:base is the root CONDA_EXE names" \
    "3.1.4" "$(reg "$D" tool probe basetool 2>/dev/null)"

reg_q "$D" tool add dup --location conda:nosuch
ERR="$(reg "$D" tool probe dup 2>&1 >/dev/null)"
expect_fail "a missing environment is not answered from PATH" \
    reg_q "$D" tool probe dup
expect_pass "... it is location-missing, naming the location" \
    grep -q "location-missing.*conda:nosuch" <<<"$ERR"
expect_fail "... and is not reported as not-installed" grep -q "not-installed" <<<"$ERR"

C="$(make_env "$ENVS" envC)"
reg_q "$D" tool add dup --location conda:envC
expect_pass "an environment that exists but lacks the tool is location-missing too" \
    bash -c 'python3 -B "$1" --root "$2" tool probe dup 2>&1 | grep -q location-missing' _ "$REG" "$D"

# A directory without conda-meta/ is not an environment.
mkdir -p "$ENVS/notanenv/bin"
fake_tool "$ENVS/notanenv" dup "dup 9.9.9" "Usage: dup"
reg_q "$D" tool add dup --location conda:notanenv
expect_pass "a directory with no conda-meta/ is not an environment" \
    bash -c 'python3 -B "$1" --root "$2" tool probe dup 2>&1 | grep -q location-missing' _ "$REG" "$D"

printf '\n=== conda environments are found by reading, never by running conda ===\n'

D="$(new_repo)"
# CONDA_EXE's conda exits 99 if anything runs it; a probe that succeeds proves nothing did.
OTHER_ENVS="$SANDBOX_ROOT/other-envs"
X="$(make_env "$OTHER_ENVS" side)"
fake_tool "$X" sidetool "sidetool 4.5.6" "Usage: sidetool"
reg_q "$D" tool add sidetool --location conda:side
expect_fail "an environment outside every known envs dir is not found" \
    reg_q "$D" tool probe sidetool
expect_eq "CONDA_ENVS_DIRS adds an envs dir" \
    "4.5.6" "$(CONDA_ENVS_DIRS="$OTHER_ENVS" reg "$D" tool probe sidetool 2>/dev/null)"
expect_eq "CONDA_ENVS_PATH, the older name, does too" \
    "4.5.6" "$(CONDA_ENVS_PATH="$OTHER_ENVS" reg "$D" tool probe sidetool 2>/dev/null)"
expect_eq "MAMBA_ROOT_PREFIX names a root whose envs/ is searched" \
    "4.5.6" "$(env -u CONDA_EXE MAMBA_ROOT_PREFIX="$SANDBOX_ROOT/mamba" bash -c 'mkdir -p "$MAMBA_ROOT_PREFIX/envs" && cp -a "$1" "$MAMBA_ROOT_PREFIX/envs/" && python3 -B "$2" --root "$3" tool probe sidetool 2>/dev/null' _ "$X" "$REG" "$D")"

# A prefix environment (conda create -p) is listed in environments.txt only.
P="$(make_env "$SANDBOX_ROOT/projects/thing" penv)"
fake_tool "$P" prefixtool "prefixtool 7.0.1" "Usage: prefixtool"
mkdir -p "$HOME/.conda"
printf '%s\n%s\n' "$SANDBOX_ROOT/gone/stale" "$P" > "$HOME/.conda/environments.txt"
reg_q "$D" tool add prefixtool --location conda:penv
expect_eq "an environment listed in ~/.conda/environments.txt resolves by its directory name" \
    "7.0.1" "$(reg "$D" tool probe prefixtool 2>/dev/null)"

# Two different environments of one name: never the first one found.
Y="$(make_env "$SANDBOX_ROOT/second-envs" side)"
fake_tool "$Y" sidetool "sidetool 4.6.0" "Usage: sidetool"
ERR="$(CONDA_ENVS_DIRS="$OTHER_ENVS:$SANDBOX_ROOT/second-envs" reg "$D" tool probe sidetool 2>&1 >/dev/null)"
expect_pass "one name in two envs dirs is ambiguous-location" \
    grep -q "ambiguous-location" <<<"$ERR"
expect_pass "... naming both prefixes" \
    bash -c 'grep -q "other-envs/side" <<<"$1" && grep -q "second-envs/side" <<<"$1"' _ "$ERR"
expect_eq "... while one environment reached two ways is still one" \
    "4.5.6" "$(printf '%s\n' "$X" >> "$HOME/.conda/environments.txt"; CONDA_ENVS_DIRS="$OTHER_ENVS" reg "$D" tool probe sidetool 2>/dev/null)"

printf '\n=== repo:<dir> resolves a tool vendored into the repository ===\n'

D="$(new_repo)"
fake_tool "$D/tools/vend" vendtool "vendtool 5.0.0" "Usage: vendtool"
fake_tool "$D" vendtool "vendtool 0.1.0" "Usage: vendtool"
use_path "$D/bin"
reg_q "$D" tool add vendtool --location repo:tools/vend/bin
expect_eq "repo:<dir> wins over a copy on PATH" \
    "5.0.0" "$(reg "$D" tool probe vendtool 2>/dev/null)"
expect_eq "... from any working directory, since the dir is relative to the root" \
    "5.0.0" "$(cd / && python3 -B "$REG_CLI" --root "$D" tool probe vendtool 2>/dev/null)"
reg_q "$D" tool add vendtool --location repo:tools/missing
expect_pass "a repo dir that does not exist is location-missing" \
    bash -c 'python3 -B "$1" --root "$2" tool probe vendtool 2>&1 | grep -q location-missing' _ "$REG" "$D"

printf '\n=== capture uses the same resolver, and the meta says where it looked ===\n'

D="$(new_repo)"
use_path "$A/bin" "$B/bin"
reg_q "$D" tool add dup --location conda:envB
expect_pass "capture of a conda-located tool succeeds" reg_q "$D" tool capture dup
expect_pass "... files the help under the declared environment's version" \
    test -f "$D/docs/help/dup/2.0.0/root.txt"
expect_pass "... from that environment's binary" \
    grep -q -- '--new' "$D/docs/help/dup/2.0.0/root.txt"
expect_fail "... and never under the PATH copy's" test -d "$D/docs/help/dup/1.0.0"
META="$D/docs/help/dup/2.0.0/meta"
expect_pass "meta records the location" grep -qx 'location: conda:envB' "$META"
expect_pass "meta records the version source" grep -qx 'version_source: --version' "$META"
expect_pass "meta's binary is the environment's" grep -q "^binary: .*envB/bin/dup" "$META"
expect_pass "tool show prints the location" \
    bash -c 'python3 -B "$1" --root "$2" tool show dup | grep -q "location conda:envB"' _ "$REG" "$D"

reg_q "$D" tool add pathtool
fake_tool "$D" pathtool "pathtool 1.2.3" "Usage: pathtool"
use_path "$D/bin"
reg_q "$D" tool capture pathtool
expect_pass "a PATH-resolved capture records location: path" \
    grep -qx 'location: path' "$D/docs/help/pathtool/1.2.3/meta"

reg_q "$D" tool add dup --location conda:nosuch
OUT="$(reg "$D" tool capture dup 2>&1)"; RC=$?
expect_eq "capture skips a missing location, as it skips a missing tool" "0" "$RC"
expect_pass "... and says which location is missing" grep -q "conda:nosuch" <<<"$OUT"

reg_q "$D" tool add sidetool --location conda:side
OUT="$(CONDA_ENVS_DIRS="$OTHER_ENVS:$SANDBOX_ROOT/second-envs" reg "$D" tool capture sidetool 2>&1)"; RC=$?
expect_fail "capture fails an ambiguous location: the tool is here and reg will not choose" \
    test "$RC" -eq 0
expect_pass "... naming it" grep -q "ambiguous-location" <<<"$OUT"

printf '\n=== conda-pkg: the version from the environment, not the tool ===\n'

D="$(new_repo)"
E="$(make_env "$ENVS" eggnog)"
versionless_tool "$E" download_eggnog_data.py "usage: download_eggnog_data.py [--data_dir DIR]"
conda_record "$E" eggnog-mapper 2.1.13
# A different package whose name the glob `eggnog-mapper-*` would also match.
conda_record "$E" eggnog-mapper-data 5.0.2
reg_q "$D" tool add download_eggnog_data.py --location conda:eggnog --version-cmd conda-pkg:eggnog-mapper
expect_eq "conda-pkg reads the package's version, not the longer-named package's" \
    "2.1.13" "$(reg "$D" tool probe download_eggnog_data.py 2>/dev/null)"
expect_pass "a tool with no version flag is captured" \
    reg_q "$D" tool capture download_eggnog_data.py
META="$D/docs/help/download_eggnog_data.py/2.1.13/meta"
expect_pass "... meta names the version source" \
    grep -qx 'version_source: conda-pkg:eggnog-mapper' "$META"
expect_pass "... and version_raw is the conda-meta record it was read from" \
    grep -q '^version_raw: .*eggnog/conda-meta/eggnog-mapper-2.1.13-0.json' "$META"

reg_q "$D" tool add download_eggnog_data.py --version-re '^([0-9]+[.][0-9]+)'
expect_eq "version_re applies to the source's text as to a tool's output" \
    "2.1" "$(reg "$D" tool probe download_eggnog_data.py 2>/dev/null)"
reg_q "$D" tool add download_eggnog_data.py --version-re ''

conda_record "$E" eggnog-mapper 2.1.12
ERR="$(reg "$D" tool probe download_eggnog_data.py 2>&1 >/dev/null)"
expect_pass "two records of the package disagreeing is ambiguous-version" \
    grep -q "ambiguous-version" <<<"$ERR"
expect_pass "... naming both versions" \
    bash -c 'grep -q "2.1.12" <<<"$1" && grep -q "2.1.13" <<<"$1"' _ "$ERR"
rm "$E/conda-meta/eggnog-mapper-2.1.12-0.json"

reg_q "$D" tool add download_eggnog_data.py --version-cmd conda-pkg:no-such-package
expect_pass "a package not in the environment is no-version-in-output" \
    bash -c 'python3 -B "$1" --root "$2" tool probe download_eggnog_data.py 2>&1 | grep -q no-version-in-output' _ "$REG" "$D"

# Resolved on PATH, from a directory that is not an environment.
versionless_tool "$D" plainbin "usage: plainbin"
use_path "$D/bin"
reg_q "$D" tool add plainbin --version-cmd conda-pkg:plainbin
ERR="$(reg "$D" tool probe plainbin 2>&1 >/dev/null)"
expect_pass "conda-pkg for a binary outside any environment is version-command-failed" \
    grep -q "version-command-failed" <<<"$ERR"

printf '\n=== git-rev: the revision of a checkout, -dirty kept ===\n'

D="$(new_repo)"
CK="$D/vendor/clean"
mkdir -p "$CK"
git -C "$CK" init -q
printf 'print(1)\n' > "$CK/run.py"
git -C "$CK" add run.py
git -C "$CK" -c user.name=t -c user.email=t@example.com commit -qm one
versionless_tool "$CK" cleantool "usage: cleantool [--input FILE]"
reg_q "$D" tool add cleantool --location repo:vendor/clean/bin --version-cmd git-rev:vendor/clean
# bin/ is untracked, so the checkout is dirty from the start: commit it.
git -C "$CK" add bin
git -C "$CK" -c user.name=t -c user.email=t@example.com commit -qm two
REV="$(git -C "$CK" rev-parse --short HEAD)"
expect_eq "git-rev reads the checkout's revision" \
    "$REV" "$(reg "$D" tool probe cleantool 2>/dev/null)"
printf 'print(2)\n' > "$CK/run.py"
expect_eq "a modified checkout is <rev>-dirty, never the clean revision" \
    "$REV-dirty" "$(reg "$D" tool probe cleantool 2>/dev/null)"
reg_q "$D" tool capture cleantool
expect_pass "... and its help is filed under <rev>-dirty" \
    test -f "$D/docs/help/cleantool/$REV-dirty/root.txt"
expect_pass "... with the version source in the meta" \
    grep -qx 'version_source: git-rev:vendor/clean' "$D/docs/help/cleantool/$REV-dirty/meta"

OTHER_REPO="$SANDBOX_ROOT/otherrepo"
git init -q "$OTHER_REPO"
git -C "$OTHER_REPO" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m other
expect_eq "a caller's GIT_DIR cannot point git-rev at another repository" \
    "$REV-dirty" "$(GIT_DIR="$OTHER_REPO/.git" reg "$D" tool probe cleantool 2>/dev/null)"

reg_q "$D" tool add cleantool --version-cmd git-rev:vendor/nothere
ERR="$(reg "$D" tool probe cleantool 2>&1 >/dev/null)"
expect_pass "a git-rev dir that is no checkout is version-command-failed" \
    grep -q "version-command-failed" <<<"$ERR"

printf '\n=== free shell is refused, and never run ===\n'

D="$(new_repo)"
fake_tool "$D" shtool "shtool 1.0.0" "Usage: shtool"
use_path "$D/bin"
MARK="$SANDBOX_ROOT/sh-ran"
# A manifest from before this release, written by hand: the line still loads.
printf 'shtool\tany\tsh:touch %s\n' "$MARK" >> "$D/.reg/tools"
expect_eq "an sh: version_cmd still loads, so the tool stays declared" \
    "sh:touch $MARK" "$(reg "$D" tool list --field version_cmd shtool 2>/dev/null)"
ERR="$(reg "$D" tool probe shtool 2>&1 >/dev/null)"
expect_pass "probing it is bad-version-source" grep -q "bad-version-source" <<<"$ERR"
reg_q "$D" tool capture shtool
expect_fail "... and nothing ran: no probe, no capture touched the marker" test -e "$MARK"
BEFORE="$(cat "$D/.reg/tools")"
(cd "$D" && python3 -B "$REG_CLI" tool add other --version-cmd "sh:echo 1.0" >/dev/null 2>&1); RC=$?
expect_eq "tool add --version-cmd sh:... is a usage error" "2" "$RC"
expect_eq "... and writes nothing" "$BEFORE" "$(cat "$D/.reg/tools")"
for bad in "conda-pkg:" "conda-pkg:a b" "git-rev:" "git-rev:../up" "git-rev:/abs"; do
    (cd "$D" && python3 -B "$REG_CLI" tool add other --version-cmd "$bad" >/dev/null 2>&1); RC=$?
    expect_eq "tool add --version-cmd '$bad' is a usage error" "2" "$RC"
done

printf '\n=== a tool asked through its own flag keeps every old cause ===\n'

D="$(new_repo)"
cat > "$D/bin/usagetool" <<'EOF'
#!/usr/bin/env bash
echo "usage: usagetool [-x]" >&2
exit 2
EOF
chmod +x "$D/bin/usagetool"
fake_tool "$D" curlish "curl 8.5.0 (x86_64-pc-linux-gnu) libcurl/8.5.0 OpenSSL/3.0.13 zlib/1.3" "Usage: curlish"
use_path "$D/bin"
reg_q "$D" tool add usagetool curlish
expect_pass "usage text and exit 2 is still no-version-in-output, a declaration fault" \
    bash -c 'python3 -B "$1" --root "$2" tool probe usagetool 2>&1 | grep -q no-version-in-output' _ "$REG" "$D"
expect_eq "a banner naming several versions still reads as the first" \
    "8.5.0" "$(reg "$D" tool probe curlish 2>/dev/null)"

printf '\n=== doctor reports a missing location apart from a missing tool ===\n'

D="$(new_repo)"
use_path "$A/bin"
reg_q "$D" tool add dup --location conda:envB
reg_q "$D" tool add gone-tool
reg_q "$D" tool add lost --location conda:nosuch
DOC="$(reg "$D" doctor 2>&1)"
expect_pass "doctor names the tool whose declared location is missing" \
    bash -c 'grep -i "location" <<<"$1" | grep -q "lost"' _ "$DOC"
expect_pass "... and the tool that is simply absent" \
    grep -q "absent: gone-tool" <<<"$DOC"
expect_fail "... without calling the conda-located tool absent" \
    bash -c 'grep "absent:" <<<"$1" | grep -q "dup"' _ "$DOC"
reg_q "$D" tool add sidetool --location conda:side
DOC="$(CONDA_ENVS_DIRS="$OTHER_ENVS:$SANDBOX_ROOT/second-envs" reg "$D" doctor 2>&1)"
expect_pass "doctor warns on an ambiguous location" \
    bash -c 'grep -i "ambiguous" <<<"$1" | grep -q "sidetool"' _ "$DOC"

D="$(new_repo)"
reg_q "$D" tool add dup --location conda:envB
expect_pass "doctor is OK when every tool resolves, conda-located ones included" \
    bash -c 'python3 -B "$1" --root "$2" doctor 2>&1 | grep -q "all 1 declared tool(s) resolve"' _ "$REG" "$D"

printf '\n=== captures with non-numeric versions are ordered by capture date ===\n'

D="$(new_repo)"
newest() {
    python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); from reglib import tools; print(tools.newest_capture(sys.argv[2], sys.argv[3]))' "$LIB" "$1" "$2"
}
finished() {
    python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); from reglib import tools; print(tools.finished_captures(sys.argv[2], [sys.argv[3]]).get(sys.argv[3], ""))' "$LIB" "$1" "$2"
}
fake_capture() {  # fake_capture <repo> <tool> <version> <captured date>
    mkdir -p "$1/docs/help/$2/$3"
    printf 'Usage: %s\n' "$2" > "$1/docs/help/$2/$3/root.txt"
    printf -- '---\ntool: %s\nversion: %s\ncaptured: %s\n---\n' "$2" "$3" "$4" > "$1/docs/help/$2/$3/meta"
}
fake_capture "$D" revtool zzz1111 2026-10-01
fake_capture "$D" revtool aaa2222 2026-10-03
expect_eq "the later capture is newest, whatever the revision's letters" \
    "aaa2222" "$(newest "$D" revtool)"
fake_capture "$D" revtool bbb3333 2026-10-03
expect_eq "a same-day tie falls back to lexical order" \
    "bbb3333" "$(newest "$D" revtool)"
fake_capture "$D" revtool 1.0.0 2020-01-01
expect_eq "an all-numeric version still outranks every non-numeric one" \
    "1.0.0" "$(newest "$D" revtool)"
fake_capture "$D" halfrev zzz1111 2026-10-01
mkdir -p "$D/docs/help/halfrev/aaa0000"
expect_eq "a non-numeric directory with no meta counts as the newest" \
    "aaa0000" "$(newest "$D" halfrev)"
expect_eq "... so the tool drops out of the finished captures (ADR-0117)" \
    "" "$(finished "$D" halfrev)"

printf '\n=== .reg/tools.local says where a tool is on this machine only (TODO-0500) ===\n'

# The shared manifest can name only portable places. A prefix only this host
# has -- an install under /opt, a checkout in someone's home -- goes in an
# untracked .reg/tools.local, `name<TAB>location`, read by the one resolver.
D="$(new_repo)"
HOSTDIR="$SANDBOX_ROOT/opt/detector/bin"
fake_tool "$SANDBOX_ROOT/opt/detector" detector "Detector 2.0.1" "Usage: detector [--level L]"
use_path "$A/bin" "$B/bin"
reg_q "$D" tool add detector --location conda:nosuch
reg_q "$D" tool add dup --location conda:envA
expect_fail "without an override, a location this host lacks is missing" \
    reg_q "$D" tool probe detector
printf '# this machine only\ndetector\t%s\n\ndup\tconda:envB\n' "$HOSTDIR" > "$D/.reg/tools.local"
expect_eq "an absolute directory in tools.local resolves the tool" \
    "2.0.1" "$(reg "$D" tool probe detector 2>/dev/null)"
expect_eq "a portable location in tools.local replaces the declared one here" \
    "2.0.0" "$(reg "$D" tool probe dup 2>/dev/null)"
expect_pass "... and the shared manifest is untouched" \
    grep -qP '^dup\tconda:envA\t--version$' "$D/.reg/tools"
expect_eq "tool list --field location still reads the manifest" \
    "conda:envA" "$(reg "$D" tool list --field location dup)"
expect_pass "tool list shows the override beside the declared location" \
    bash -c 'python3 -B "$1" --root "$2" tool list | grep "^dup" | grep -q "here:conda:envB"' _ "$REG" "$D"
printf 'home\t~/hostbin\n' >> "$D/.reg/tools.local"
mkdir -p "$HOME/hostbin"
fake_tool "$SANDBOX_ROOT/hometool" home "home 1.1.1" "Usage: home"
mv "$SANDBOX_ROOT/hometool/bin/home" "$HOME/hostbin/home"
reg_q "$D" tool add home
expect_eq "~/ in tools.local is this user's home" \
    "1.1.1" "$(reg "$D" tool probe home 2>/dev/null)"

reg_q "$D" tool capture detector
META="$D/docs/help/detector/2.0.1/meta"
expect_pass "capture through an override succeeds" test -f "$META"
expect_pass "... the meta's location is the override's" grep -qx "location: $HOSTDIR" "$META"
expect_pass "... and the meta says tools.local decided it" grep -qx 'location_from: .reg/tools.local' "$META"
expect_pass "tool show says so too" \
    bash -c 'python3 -B "$1" --root "$2" tool show detector | grep -q "location .*from .reg/tools.local"' _ "$REG" "$D"
reg_q "$D" tool capture home
expect_pass "a home location is written with ~, as the binary is" \
    grep -qx 'location: ~/hostbin' "$D/docs/help/home/1.1.1/meta"

printf 'detector\t%s\n' "$SANDBOX_ROOT/elsewhere" > "$D/.reg/tools.local"
ERR="$(reg "$D" tool probe detector 2>&1 >/dev/null)"
expect_pass "an override whose directory lacks the tool is location-missing" \
    grep -q "location-missing" <<<"$ERR"
expect_fail "... never the declared location, nor PATH" \
    bash -c 'PATH="$1:$PATH" python3 -B "$2" --root "$3" tool probe detector >/dev/null 2>&1' _ "$HOSTDIR" "$REG" "$D"

for bad in "relative/dir" "repo:../up" "conda:a/b" ""; do
    printf 'dup\t%s\n' "$bad" > "$D/.reg/tools.local"
    ERR="$(reg "$D" tool probe dup 2>&1 >/dev/null)"
    expect_fail "a bad override ('$bad') is not answered from the declared location" \
        reg_q "$D" tool probe dup
    expect_pass "... it is bad-location, naming tools.local" \
        bash -c 'grep -q "bad-location" <<<"$1" && grep -q "tools.local" <<<"$1"' _ "$ERR"
done
printf 'dup\tconda:envA\ndup\tconda:envB\n' > "$D/.reg/tools.local"
expect_fail "two rows for one tool are refused, not resolved to either" \
    reg_q "$D" tool probe dup
expect_pass "lint never reads tools.local: it is this machine's, not the commit's" \
    reg_q "$D" lint

rm -f "$D/.reg/tools.local"; mkdir "$D/.reg/tools.local"
ERR="$(reg "$D" tool probe dup 2>&1 >/dev/null)"
expect_fail "an unreadable tools.local is not read as no override" \
    reg_q "$D" tool probe dup
expect_pass "... it is location-unreadable" grep -q "location-unreadable" <<<"$ERR"
rmdir "$D/.reg/tools.local"

printf 'detector\t%s\nghost\t/nowhere\n' "$HOSTDIR" > "$D/.reg/tools.local"
DOC="$(reg "$D" doctor 2>&1)"
expect_pass "doctor lists the tools an override locates" \
    bash -c 'grep "tools.local" <<<"$1" | grep -q "detector"' _ "$DOC"
printf 'dup\trelative/dir\n' >> "$D/.reg/tools.local"
DOC="$(reg "$D" doctor 2>&1)"; RC=$?
expect_eq "doctor exits 1 on a bad override" "1" "$RC"
expect_pass "... naming the line" bash -c 'grep "tools.local" <<<"$1" | grep -q "relative/dir"' _ "$DOC"

test_summary
