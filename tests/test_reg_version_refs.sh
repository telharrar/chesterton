#!/usr/bin/env bash
# Description: every release tag the docs tell a reader to use is the current
# __version__ (ADR-0489).
#
# Every change ships as its own release, so __version__ moves often, and the
# README names the tag in four places a reader copies verbatim: the uv and pipx
# install lines, the clone, and the CI snippet's clone. One left behind installs
# an older reg than the README describes -- or, for a tag cut after the last
# docs edit, one that does not have the feature the next paragraph explains.
# The pre-commit `rev:` example is pinned the same way.
#
# Runnable directly; stdlib python3 only, like reg itself.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(dirname "$TEST_DIR")"
# shellcheck source=./_test_lib.sh
source "$TEST_DIR/_test_lib.sh"

version="$(sed -n 's/^__version__ = "\(.*\)"$/\1/p' "$REPO_ROOT/reg.py")"
expect_pass "reg.py declares __version__" test -n "$version"

printf 'tags the docs name\n'
# Every vX.Y.Z in a context a reader runs or pastes: an @tag, a --branch, a rev:.
refs="$(grep -noE '(@|--branch |rev: )v[0-9]+\.[0-9]+\.[0-9]+' \
    "$REPO_ROOT/README.md" "$REPO_ROOT/.pre-commit-hooks.yaml")"
expect_pass "the docs name at least one tag" test -n "$refs"
stale="$(grep -v "v${version}\$" <<<"$refs")"
expect_eq "every tag the docs name is v$version" "" "$stale"

printf 'the stated version\n'
stated="$(sed -n 's/^Version \([0-9]*\.[0-9]*\.[0-9]*\)\..*/\1/p' "$REPO_ROOT/README.md")"
expect_eq "README's Status names $version" "$version" "$stated"
expect_pass "CHANGELOG has a section for $version" \
    grep -qE "^## \[$version\]" "$REPO_ROOT/CHANGELOG.md"

# The plugin's version decides when an installed copy updates (ADR-0523):
# Claude Code keeps the cached copy until the string changes, so one left
# behind holds every plugin user on the release it names.
plugin_version="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' \
    "$REPO_ROOT/.claude-plugin/plugin.json")"
expect_eq "the plugin's version is $version" "$version" "$plugin_version"

test_summary
