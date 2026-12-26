---
id: ADR-0279
kind: decision
title: A falsifier is a prose claim in reopen_when and an optional command in check; reg verify runs checks, opt-in, and nothing else does
disposition: accepted
reason: "The field asked for commands nobody could run: 111 of the 164 falsifiers in the registry it was measured on mixed prose with a command, and the hook's budget paid for that command text on every prompt. The split lets reopen_when stay the claim the hook delivers and check be evaluated on request, with four outcomes so a check that cannot be measured never reads as one that passed."
reopen_when: A check is executed from lint, a pre-commit hook or CI rather than only by a person who ran `reg verify`; or `command-in-falsifier` warnings climb back above 10 in this repository.
check: test -n "$(grep -rE "(^|[[:space:]])(import|from) verify" reg.py reglib/*.py|grep -vE "lib/verify\.py:|reg\.py:[ ]+from reglib import verify as verify_mod$")$(grep -rE "reg(\.py)? +verify" hooks .pre-commit-config.yaml .github/workflows|grep -v "#")" || test "$(python3 -B reg.py lint 2>/dev/null|grep -c command-in-falsifier)" -gt 10
affects:
  - reglib/verify.py
  - reglib/record.py
  - reglib/lint.py
  - skills/reg-curate-docs/SKILL.md
  - skills/reg-curate-docs/file-contracts.md
  - skills/decision-registry/SKILL.md
  - tests/check-suite.sh
  - tests/test_reg_verify.sh
  - tests/_skill_examples.py
created: 2026-09-15
updated: 2026-12-26
---

Measured over 164 falsifiers: 25 a bare command, 86 a sentence plus "Check with: <cmd>", the rest
prose; median 218 characters, clipped to 240 by the hook on every prompt touching an anchored file.

`reopen_when` keeps the claim and stays budgeted, injected and rendered. `check` holds the command
and is none of those: `reg show` and `--json` print it; the hook, `reg render` and
`reg query --compact` never do; citation scanning skips it, so an id inside a grep pattern is not a
citation.

Execution is deliberately conspicuous, because a YAML field does not look executable: disabled
until the config says `verify: enabled`, every command echoed first, a hard timeout, nothing
written back, the caller's environment inherited unchanged. `reglib/verify.py` is imported lazily
by `cmd_verify` alone, so lint, the pre-commit gate and the hook cannot reach a repository-supplied
command; this record's check pins that. For the same reason `reg verify` belongs on no agent
allow-list.

Four outcomes: NO-CHECK, HOLDS, REOPEN and UNEVALUABLE map onto exit 0, 5 and 4, so "could not
measure" never reads as "holds". REOPEN is 5, not 3, because 3 is every command's "no repository".

Migration uses "The check exits 0." for a bare command until a human supplies the claim.

The suite adapter reverses only exit 0 and 1. Shell negation also turns missing scripts and usage errors into reopening evidence. MCP verification requires a working SDK so a skipped session cannot establish a result.
