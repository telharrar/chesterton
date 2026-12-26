#!/usr/bin/env bash
# Description: the shipped skills install outside Claude Code: they meet the
# Agent Skills spec, and Hermes Agent's tap install would accept them (ADR-0530).
#
# `hermes skills tap add telharrar/chesterton` lists every skills/<name>/ with a
# SKILL.md, and an install copies the whole directory. Two things would make
# that fail with nothing in this repository noticing:
#
#   * SPEC: a name that is not its directory or not [a-z0-9-], an over-long
#     description or compatibility, or a link out of the skill directory that
#     dangles once the skill is installed alone.
#   * HERMES'S SCANNER: a `dangerous` verdict blocks the install even with
#     --force. reg-curate-docs got one from a single "don't do this" bullet
#     that began with an editing verb and named AGENTS.md.
#
# The spec half runs everywhere. The Hermes half needs `hermes` on PATH: it
# runs Hermes's own read-only validator and scanner from the user's install,
# and skips, saying so, where there is none (CI has none).
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"
SKILLS="$REPO_ROOT/skills"

printf 'the Agent Skills spec\n'
spec="$(python3 - "$SKILLS" <<'PY'
import os, re, sys
root = sys.argv[1]
for name in sorted(os.listdir(root)):
    path = os.path.join(root, name, "SKILL.md")
    if not os.path.isfile(path):
        continue
    text = open(path, encoding="utf-8").read()
    m = re.match(r"---\n(.*?)\n---\n", text, re.S)
    if not m:
        print(f"{name}: no frontmatter"); continue
    top = dict(re.findall(r"^([a-z][\w-]*):[ \t]*(.*)$", m.group(1), re.M))
    if top.get("name") != name:
        print(f"{name}: name {top.get('name')!r} is not the directory name")
    if not re.fullmatch(r"[a-z0-9]+(-[a-z0-9]+)*", name) or len(name) > 64:
        print(f"{name}: name breaks the spec's [a-z0-9-], 1-64 rule")
    if not 1 <= len(top.get("description", "")) <= 1024:
        print(f"{name}: description is {len(top.get('description', ''))} chars, not 1-1024")
    if len(top.get("compatibility", "")) > 500:
        print(f"{name}: compatibility is over 500 chars")
    for key in ("license", "compatibility"):
        if not top.get(key):
            print(f"{name}: no {key}")
    for link in re.findall(r"\]\(([^)#\s]+)", text):
        if "://" in link or link.startswith("mailto:"):
            continue
        target = os.path.normpath(os.path.join(root, name, link))
        if not target.startswith(os.path.join(root, name) + os.sep):
            print(f"{name}: link {link} leaves the skill directory")
        elif not os.path.exists(target):
            print(f"{name}: link {link} does not resolve")
    print(f"{name}: ok")
PY
)"
for skill in decision-registry reg-curate-docs; do
    expect_pass "$skill is a skill directory" grep -qx "$skill: ok" <<<"$spec"
done
expect_eq "every skill meets the spec" "" "$(grep -v ': ok$' <<<"$spec")"

expect_pass "skill commands and disposition tables match the CLI" \
    python3 -B "$TEST_DIR/_skill_examples.py"

printf "Hermes Agent's own checks\n"
if ! command -v hermes >/dev/null 2>&1 || [[ -n "${REG_TEST_NO_HERMES-}" ]]; then
    printf 'SKIP hermes is not on PATH; the spec checks above still ran\n'
    test_summary
    exit $?
fi
runtime="$(hermes --print-runtime-command)"
py="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])[0])' "$runtime")"
engine="$(python3 -c 'import json,re,sys; print(re.search(r"sys\.path\.insert\(0, \x27([^\x27]+)\x27\)", json.loads(sys.argv[1])[-1]).group(1))' "$runtime")"
expect_pass "hermes names its interpreter and engine" test -x "$py" -a -d "$engine"
out="$("$py" -I "$TEST_DIR/_hermes_skill_check.py" "$engine" "$SKILLS")"
expect_pass "Hermes's checks ran" python3 -c 'import json,sys; json.loads(sys.stdin.read())' <<<"$out"
for skill in decision-registry reg-curate-docs; do
    field() { python3 -c 'import json,sys; v=json.loads(sys.stdin.read())[sys.argv[1]][sys.argv[2]]; print(json.dumps(v))' "$skill" "$1" <<<"$out"; }
    expect_eq "$skill: Hermes accepts its frontmatter" '"ok"' "$(field frontmatter)"
    expect_pass "$skill: Hermes does not refuse its links as traversal" test "$(field referenced)" != null
    expect_eq "$skill: the scanner allows the install" "true" "$(field allowed)"
    expect_eq "$skill: ...with no critical or high finding" "[]" "$(field serious)"
done

test_summary
