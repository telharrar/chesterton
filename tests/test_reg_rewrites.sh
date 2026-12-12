#!/usr/bin/env bash
# Description: the commands that rewrite text reg does not own -- renumber,
# reanchor, compact -- change what they were asked to and nothing else, and
# lint reads code as code.
#
# Each case is one an audit (2026-11-10) found broken:
#   * renumber left `@reg 3` dangling (lint then blocks), rewrote another
#     record's legacy_id (corrupting where an import came from), and left the
#     record's .reg/lint-acks lines on the old id.
#   * reanchor failed outright on a one-anchor `symbols:` written on its key's line.
#   * lint's blocking dangling-reference read ids inside a ~~~ block.
#   * compact cut a field at "e.g." as if it ended a sentence.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"

SANDBOX="$(mktemp -d)"
cleanup() { rm -rf "${SANDBOX:?}"; return 0; }
trap cleanup EXIT
G=(-c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null)

reg() { python3 -B "$REG_CLI" --root "$D" "$@"; }
fresh() {
    D="$(mktemp -d "$SANDBOX/repo.XXXXXX")"
    mkdir -p "$D/src"
    printf 'def main():\n    return 1\n' > "$D/src/a.py"
    git -C "$D" init -q
    reg init >/dev/null 2>&1
}
mk() {  # mk <title> [extra flags]
    local title="$1"; shift
    reg new --kind decision --title "$title" --disposition accepted --affects src/a.py \
        --reason r --reopen-when w "$@" >/dev/null 2>&1 || { printf 'reg new failed: %s\n' "$title"; exit 1; }
}
header_set() {  # header_set <file> <line to add after the id line>
    python3 - "$1" "$2" <<'PY'
import sys
p, add = sys.argv[1], sys.argv[2]
t = open(p).read().split("\n")
t.insert(next(i for i, l in enumerate(t) if l.startswith("id:")) + 1, add)
open(p, "w").write("\n".join(t))
PY
}

printf 'renumber\n'
fresh
mk 'One'; mk 'Two'; mk 'Three'
printf '# @reg 3\n# @reg ADR-3\n# @reg ADR-0003\nx = 1\n' > "$D/src/b.py"
TWO="$(ls "$D"/docs/adr/ADR-0002-*.md)"
header_set "$TWO" 'legacy_id: ADR-0003'
printf 'ADR-0003 body-placeholder kept on purpose\n' > "$D/.reg/lint-acks"
expect_pass "the markers lint clean before" bash -c "python3 -B '$REG_CLI' --root '$D' lint 2>&1 | grep -vq dangling-marker"
reg renumber "$(cd "$D" && ls docs/adr/ADR-0003-*.md)" 20 >/dev/null 2>&1
expect_eq "every spelling of the number moves" "3" "$(grep -c '@reg ADR-0020' "$D/src/b.py")"
expect_fail "...so lint finds no dangling marker" bash -c "python3 -B '$REG_CLI' --root '$D' lint 2>&1 | grep -q dangling-marker"
expect_pass "another record's legacy_id is provenance, left as it was" grep -qx 'legacy_id: ADR-0003' "$TWO"
expect_pass "the lint-acks line follows the record" grep -qx 'ADR-0020 body-placeholder kept on purpose' "$D/.reg/lint-acks"

printf 'reanchor\n'
fresh
mk 'Main is the entry point' --symbol 'src/a.py::main'
mk 'A plain anchor'
F1="$(ls "$D"/docs/adr/ADR-0001-*.md)"
python3 - "$F1" <<'PY'
import re, sys
p = sys.argv[1]; t = open(p).read()
open(p, "w").write(re.sub(r"symbols:\n  - (\S+)\n", r"symbols: \1\n", t))
PY
expect_pass "the one-line symbols: lints clean" grep -qx 'symbols: src/a.py::main' "$F1"
git "${G[@]}" -C "$D" add -A && git "${G[@]}" -C "$D" commit -qm seed
git "${G[@]}" -C "$D" mv src/a.py src/c.py
out="$(reg reanchor 2>&1)"; rc=$?
expect_eq "reanchor follows the rename (exit 0)" "0" "$rc"
expect_pass "...through the one-line symbols:" grep -qx 'symbols: src/c.py::main' "$F1"
expect_pass "...and fixes the other record too" grep -qx '  - src/c.py' "$(ls "$D"/docs/adr/ADR-0002-*.md)"

printf 'lint reads code as code\n'
fresh
mk 'Shows a command'
F="$(ls "$D"/docs/adr/ADR-0001-*.md)"
printf '\n~~~\ngrep ADR-0999 audit.log\n~~~\n\n``a ` then ADR-0998``\n' >> "$F"
expect_pass "an id inside ~~~ or a double-backtick span is no dangling reference" reg lint

printf 'compact\n'
fresh
mk 'Retries' --reason "Retry with backoff, e.g. three attempts, because the limiter punishes bursts. $(printf 'More words here. %.0s' {1..40})"
reg compact --all --apply >/dev/null 2>&1
expect_pass "the field keeps its whole first sentence, past the e.g." \
    grep -qx 'reason: Retry with backoff, e.g. three attempts, because the limiter punishes bursts.' \
    "$(ls "$D"/docs/adr/ADR-0001-*.md)"

test_summary
