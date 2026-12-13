#!/usr/bin/env bash
# Description: the workflows run only the external code they name by commit
# (ADR-0576).
#
# A tag or a branch on someone else's repository can be moved to new code
# without a change here, and the publish job runs whatever `uses:` resolves to
# while it holds the right to upload to PyPI. So every external action is
# pinned to a full 40-character commit sha, with the release it was resolved
# from in a `# vX.Y.Z` comment beside it, which is what a reader and an update
# PR read. No checkout keeps the job's token in .git/config.
#
# The checker is run on fixtures first, so a checker that passes everything
# cannot make the real workflows look pinned.
#
# Runnable directly; stdlib python3 only, like reg itself.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"

SANDBOX="$(mktemp -d)"
trap 'rm -rf "$SANDBOX"' EXIT

# check_pins FILE... -- exit 1, naming the line, for any `uses:` that is not a
# local action or a full sha with its release beside it, and for any checkout
# that does not set persist-credentials: false.
check_pins() {
    python3 -I - "$@" <<'PY'
import re, sys

PINNED = re.compile(r"^[\w.-]+/[\w./-]+@[0-9a-f]{40}  # v\d+(\.\d+)*$")
bad = []
for path in sys.argv[1:]:
    lines = open(path, encoding="utf-8").read().splitlines()
    for i, line in enumerate(lines):
        m = re.match(r"^(\s*)(?:- )?uses:\s*(.*?)\s*$", line)
        if not m:
            continue
        ref = m.group(2)
        if ref.startswith("./"):
            continue
        if not PINNED.match(ref):
            bad.append(f"{path}:{i + 1}: not pinned to a sha with its release: {ref}")
            continue
        if ref.startswith("actions/checkout@"):
            # The step's own block: every following line indented past `- `.
            step_indent = len(m.group(1))
            block = []
            for nxt in lines[i + 1:]:
                if nxt.strip() and len(nxt) - len(nxt.lstrip()) <= step_indent:
                    break
                block.append(nxt.strip())
            if "persist-credentials: false" not in block:
                bad.append(f"{path}:{i + 1}: checkout keeps the token in .git/config")
for b in bad:
    print(b)
sys.exit(1 if bad else 0)
PY
}

printf 'the checker refuses what it is there to refuse\n'
SHA=0123456789abcdef0123456789abcdef01234567
fixture() { printf 'jobs:\n  j:\n    steps:\n%s\n' "$1" > "$SANDBOX/$2.yml"; }
fixture "      - uses: actions/setup-python@v7" major
fixture "      - uses: pypa/gh-action-pypi-publish@release/v1" branch
fixture "      - uses: astral-sh/setup-uv@v10.2.0" exact-tag
fixture "      - uses: actions/setup-python@$SHA" no-comment
fixture "      - uses: actions/setup-python@${SHA:0:12}  # v7.1.0" short-sha
fixture "      - uses: actions/checkout@$SHA  # v7.0.1" checkout-creds
fixture "      - uses: actions/checkout@$SHA  # v7.0.1
        with:
          fetch-depth: 0
      - name: next
        with:
          persist-credentials: false" checkout-creds-next-step
fixture "      - uses: actions/checkout@$SHA  # v7.0.1
        with:
          persist-credentials: false
      - uses: ./
      - name: upload
        uses: actions/upload-artifact@$SHA  # v7.0.2" good
for f in major branch exact-tag no-comment short-sha checkout-creds checkout-creds-next-step; do
    expect_fail "refuses $f" check_pins "$SANDBOX/$f.yml"
done
expect_pass "accepts a pinned step, a local action and a checkout without credentials" \
    check_pins "$SANDBOX/good.yml"

printf "this repository's workflows and its action\n"
mapfile -t files < <(ls "$REPO_ROOT"/.github/workflows/*.yml "$REPO_ROOT/action.yml")
expect_pass "there are workflows to check" test "${#files[@]}" -ge 3
out="$(check_pins "${files[@]}")"
expect_eq "every external action is pinned to a sha, every checkout drops the token" "" "$out"
expect_pass "ci.yml grants a read-only token at the top" \
    grep -Pzq '\npermissions:\n  contents: read\n' "$REPO_ROOT/.github/workflows/ci.yml"

test_summary
