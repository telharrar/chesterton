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

# check_split FILE -- the job that may upload to PyPI is not the job that runs
# the repository's code (ADR-0577): only `upload` holds id-token: write,
# it deploys to `pypi`, checks out nothing and runs no Python or uv, and it
# uploads what `build` made.
check_split() {
    python3 -I - "$1" <<'PY'
import re, sys

jobs, name = {}, None
in_jobs = False
for line in open(sys.argv[1], encoding="utf-8").read().splitlines():
    if re.match(r"^jobs:\s*$", line):
        in_jobs = True
        continue
    if in_jobs and re.match(r"^\S", line):
        in_jobs = False
    if not in_jobs:
        continue
    m = re.match(r"^  ([\w-]+):\s*$", line)
    if m:
        name = m.group(1)
        jobs[name] = []
    elif name:
        jobs[name].append(line)

bad = []
oidc = [j for j, body in jobs.items() if any(re.match(r"^\s+id-token:\s*write", l) for l in body)]
if oidc != ["upload"]:
    bad.append(f"id-token: write is held by {oidc}, not by upload alone")
upload = "\n".join(jobs.get("upload", []))
build = "\n".join(jobs.get("build", []))
if not re.search(r"^\s+needs:\s*build\s*$", upload, re.M):
    bad.append("upload does not wait for build")
if not re.search(r"^\s+name:\s*pypi\s*$", upload, re.M):
    bad.append("upload does not deploy to the pypi environment")
if re.search(r"^\s+name:\s*pypi\s*$", build, re.M):
    bad.append("build deploys to the pypi environment")
for needle in ("actions/checkout@", "actions/cache@", "setup-uv@", "setup-python@"):
    if needle in upload:
        bad.append(f"upload uses {needle}")
for word in ("python", "uv ", "pip ", "bash dist", "sh dist"):
    for l in jobs.get("upload", []):
        if not l.strip().startswith("#") and re.search(rf"(^|[\s;|&(]){re.escape(word)}", l.strip()):
            bad.append(f"upload runs {word.strip()}: {l.strip()}")
if "actions/download-artifact@" not in upload or "actions/upload-artifact@" not in build:
    bad.append("upload does not take its files from build's artifact")
for b in bad:
    print(b)
sys.exit(1 if bad else 0)
PY
}

printf 'publish.yml: building and uploading are separate jobs\n'
PUBLISH="$REPO_ROOT/.github/workflows/publish.yml"
out="$(check_split "$PUBLISH")"
expect_eq "only upload holds the OIDC permission, and it runs no repository code" "" "$out"
sed 's/^      id-token: write$/      id-token: write\n      actions: read/; s/^    permissions:$/    permissions:\n      id-token: write/' \
    "$PUBLISH" > "$SANDBOX/both.yml"
expect_fail "... a build job that also holds it is refused" check_split "$SANDBOX/both.yml"
awk '/^  upload:/{u=1} u && /^    steps:/{print; print "      - uses: actions/checkout@0123456789abcdef0123456789abcdef01234567  # v7.0.1"; next} {print}' \
    "$PUBLISH" > "$SANDBOX/checkout.yml"
expect_fail "... an upload job that checks out the repository is refused" check_split "$SANDBOX/checkout.yml"
awk '/^  upload:/{u=1} u && /^    steps:/{print; print "      - run: uv build"; next} {print}' \
    "$PUBLISH" > "$SANDBOX/rebuild.yml"
expect_fail "... an upload job that builds is refused" check_split "$SANDBOX/rebuild.yml"
for check in "refs/tags/v\$version" "compare/main...\$GITHUB_SHA" "workflows/ci.yml/runs?head_sha=\$GITHUB_SHA" \
             "\"\$digests\" != \"\$DIGESTS\"" "enable-cache: false"; do
    expect_pass "build or upload checks: $check" grep -qF "$check" "$PUBLISH"
done

test_summary
