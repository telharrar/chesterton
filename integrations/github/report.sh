#!/usr/bin/env bash
# The Chesterton GitHub Action's one step (ADR-0529): write `reg report` for
# the pull request, put it in the job summary, post it as ONE comment that
# later pushes edit in place, then run `reg lint` as the gate.
#
# Inputs arrive as environment variables from action.yml:
#   REG_PY       reg.py inside the action's own checkout (never the workspace)
#   ROOT         the registry root inside the workspace
#   BASE_SHA     the pull request's base commit; empty outside a pull request
#   HEAD_SHA     the pull request's head commit, for links to record files
#   PR_NUMBER    the pull request's number
#   REPO         owner/name
#   COMMENT      "true" to post or update the comment
#   LINT         "true" to run reg lint and fail on its errors
#   GH_TOKEN     the token gh posts with
#   GITHUB_STEP_SUMMARY, RUNNER_TEMP, GITHUB_SERVER_URL   set by the runner
#
# The comment is advisory and best-effort: a pull request from a fork gets a
# read-only token, and failing its check because a comment could not be posted
# would punish the contributor for GitHub's permission model. That failure is
# a visible warning, and the report is in the job summary either way. Lint is
# not best-effort: its exit status is this script's.
set -uo pipefail
if [[ "${TRACE-0}" == "1" ]]; then set -o xtrace; fi

reg() { python3 "$REG_PY" --root "$ROOT" "$@"; }
# No ${1,,}: macOS runners run composite steps under bash 3.2.
truthy() { case "$1" in true|True|TRUE|1|yes|Yes|YES) return 0 ;; esac; return 1; }

report_step() {
    if [[ -z "${BASE_SHA-}" ]]; then
        echo "::notice title=Chesterton::not a pull_request event, so there is no change to report on; running lint only"
        return 0
    fi
    # The default checkout is one commit deep, so the base is fetched by sha.
    if ! git -C "$ROOT" cat-file -e "$BASE_SHA^{commit}" 2>/dev/null; then  # @reg 0529
        if ! git -C "$ROOT" fetch -q --no-tags --depth=1 origin "$BASE_SHA"; then
            echo "::warning title=Chesterton::could not fetch the base commit $BASE_SHA; no report"
            return 0
        fi
    fi
    # Defaults only for a run outside a runner, which sets all three.
    local report="${RUNNER_TEMP:-/tmp}/chesterton-report.md"  # @reg 0529
    local server="${GITHUB_SERVER_URL:-https://github.com}"  # @reg 0529
    local head="${HEAD_SHA:-HEAD}"  # @reg 0529
    if ! reg report --diff "$BASE_SHA" --link-base "$server/$REPO/blob/$head" > "$report"; then
        echo "::warning title=Chesterton::reg report failed; no report"
        return 0
    fi
    if [[ -n "${GITHUB_STEP_SUMMARY-}" ]]; then
        cat "$report" >> "$GITHUB_STEP_SUMMARY"
    fi
    truthy "${COMMENT:-true}" || return 0  # @reg 0529 -- action.yml's default
    if [[ -z "${PR_NUMBER-}" ]]; then
        echo "::notice title=Chesterton::no pull request number; the report is in the job summary"
        return 0
    fi
    local marker id
    marker="$(head -1 "$report")"
    # Only a comment a bot wrote, starting with the marker: a person quoting the
    # marker must never have their comment overwritten.
    id="$(gh api --paginate "repos/$REPO/issues/$PR_NUMBER/comments" \
          --jq ".[] | select(.user.type == \"Bot\" and (.body | startswith(\"$marker\"))) | .id" \
          | head -1)"
    if [[ -n "$id" ]]; then
        gh api -X PATCH "repos/$REPO/issues/comments/$id" -F "body=@$report" >/dev/null \
            && echo "Chesterton: updated the report comment" && return 0
    else
        gh api -X POST "repos/$REPO/issues/$PR_NUMBER/comments" -F "body=@$report" >/dev/null \
            && echo "Chesterton: posted the report comment" && return 0
    fi
    echo "::warning title=Chesterton::could not post the report comment (a pull request from a fork gets a read-only token; the workflow needs 'pull-requests: write'). The report is in the job summary."
    return 0
}

report_step
if truthy "${LINT:-true}"; then  # @reg 0529 -- action.yml's default
    reg lint
    exit $?
fi
exit 0
