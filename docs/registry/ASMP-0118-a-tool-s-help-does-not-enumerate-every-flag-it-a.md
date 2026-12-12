---
id: ASMP-0118
kind: assumption
title: A tool's --help does not enumerate every flag it accepts
disposition: accepted
reason: No parsing fixes a help text that omits a flag; the check catches typos, it does not certify a flag as wrong
reopen_when: tool flags gains --strict by default or is wired into a blocking hook.
check: grep -n "strict" hooks/pre-commit-reg-scan.sh
affects:
  - reglib/tools.py
  - reg.py
created: 2026-08-30
updated: 2026-11-22
---

`tool flags` compares a long flag on a line against the long flags mentioned in the captured help.
That is only sound if a tool's `--help` names every flag it accepts, and it does not.

Measured with systemd 255.4, identical on an x86_64 and an aarch64 host:
`systemctl --user list-units --state=active --no-legend` works, and `--no-legend` has been a real
option for years, but `systemctl --help` (11953 bytes) documents `--legend=BOOL` and never
mentions `--no-legend`. The flag is reported unknown, with `--legend` as the near match. The
capture is correct, the tool is correct, and the finding is wrong.

This is why `tool flags` is advisory and exits 0, and why `--strict` is opt-in. Taken as true, the
assumption would make `--strict` safe, and `--strict` would block a commit over a working
systemctl invocation. The only complete sources are the man page or the source, neither capturable
this way.

Two mitigations exist and neither is a fix. The `help_cmd` column reaches a fuller help where one
exists (`curl --help` is 17 lines against 259 for `--help all`), and an `@reg <id>` marker retires
a verified false positive on a line.
