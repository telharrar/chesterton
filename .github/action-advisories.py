"""Ask GitHub's advisory database about every external action a workflow pins.

    python3 -I .github/action-advisories.py FILE...

GitHub raises no Dependabot alert for an action pinned by commit sha, and every
action here is pinned that way (ADR-0576), so nothing else would say that a
pinned release has an advisory. This reads each `uses: OWNER/REPO@<sha>  #
vX.Y.Z` line, checks that the tag still names that sha (the comment is what
the query trusts), and asks the database whether that release is affected.

Exit 0: every pin answered, none affected. Exit 1: an advisory names a pinned
release, or a comment does not match its sha. Exit 2: the database could not
be trusted to answer -- a query failed, or the known-affected canary came back
clean, so an empty answer would mean nothing.

Runs `gh api`, so it needs GH_TOKEN (any token; the database is public).
Stdlib only, like reg.
"""
import json
import re
import subprocess
import sys

# A pin as tests/test_reg_workflows.sh requires it, with an optional subpath.
PIN = re.compile(
    r"^\s*(?:- )?uses:\s*(?P<action>(?P<repo>[\w.-]+/[\w.-]+)(?:/[\w./-]+)?)"
    r"@(?P<sha>[0-9a-f]{40})  # v(?P<version>\d+(?:\.\d+)*)\s*$")

# A release the database is known to list as affected. If it comes back clean,
# the query is broken (renamed parameter, filtered response, wrong ecosystem),
# and every clean answer after it is worthless.
CANARY = ("pypa/gh-action-pypi-publish", "1.14.2", "GHSA-5xjx-3w67-w9x9")


class Unanswered(Exception):
    """The database or the API did not give an answer that can be trusted."""


def gh(path):
    proc = subprocess.run(["gh", "api", path], capture_output=True, text=True)
    if proc.returncode != 0:
        raise Unanswered(f"gh api {path}: {proc.stderr.strip() or 'exit %d' % proc.returncode}")
    try:
        return json.loads(proc.stdout)
    except ValueError as exc:
        raise Unanswered(f"gh api {path}: not JSON ({exc})") from exc


def advisories(package, version):
    found = gh(f"advisories?ecosystem=actions&affects={package}@{version}&per_page=100")
    if not isinstance(found, list):
        raise Unanswered(f"advisories for {package}@{version}: not a list")
    return found


def pins(paths):
    out = []
    for path in paths:
        with open(path, encoding="utf-8") as fh:
            for no, line in enumerate(fh, 1):
                m = PIN.match(line)
                if m:
                    out.append((path, no, m["action"], m["repo"], m["sha"], m["version"]))
                elif re.match(r"^\s*(?:- )?uses:\s*[^.\s]", line):
                    # Not local, not a pin this can read: refuse rather than skip.
                    raise Unanswered(f"{path}:{no}: cannot read the pin: {line.strip()}")
    return out


def main(paths):
    found = pins(paths)
    if not found:
        raise Unanswered("no pinned action found in " + " ".join(paths))
    package, version, ghsa = CANARY
    if ghsa not in [a.get("ghsa_id") for a in advisories(package, version)]:
        raise Unanswered(f"the canary {package}@{version} did not return {ghsa}; "
                         "an empty answer from this query cannot be trusted")
    bad = 0
    tagged = {}
    for path, no, action, repo, sha, version in found:
        key = (repo, version)
        if key not in tagged:
            tagged[key] = gh(f"repos/{repo}/commits/v{version}").get("sha")
        if tagged[key] != sha:
            print(f"::error file={path},line={no}::{action}@{sha[:12]} is marked v{version}, "
                  f"but v{version} is {tagged[key]}; the advisory query would ask about the wrong release")
            bad += 1
        packages = [repo] + ([action] if action != repo else [])
        for pkg in packages:
            for adv in advisories(pkg, version):
                fixed = sorted({v.get("first_patched_version") or "none"
                                for v in adv.get("vulnerabilities", [])
                                if (v.get("package") or {}).get("name") == pkg})
                print(f"::error file={path},line={no}::{pkg} v{version} is affected by "
                      f"{adv.get('ghsa_id')} ({adv.get('severity')}): {adv.get('summary')}; "
                      f"patched in {', '.join(fixed) or 'unknown'}")
                bad += 1
    if bad:
        return 1
    print(f"{len(found)} pin(s), {len({(r, v) for _, _, _, r, _, v in found})} release(s): "
          "no advisory, every tag names its sha")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Unanswered as exc:
        print(f"::error::{exc}")
        sys.exit(2)
