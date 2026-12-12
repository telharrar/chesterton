# Security policy

## Reporting a vulnerability

Please report security problems privately through GitHub's
[private vulnerability reporting](https://github.com/telharrar/chesterton/security/advisories/new),
not in a public issue. You should get a first answer within a week. Fixes ship as a patch release
like every other change.

Only the newest release is supported; there are no backports.

## What counts

reg reads repository content and runs inside editor hooks and pre-commit, so these are in scope:

- reg executing a command a repository supplies anywhere but `reg verify` (a record's `check`)
  and the tool subsystem (the `--help` and `--version` of tools `.reg/tools` declares), or
  `reg verify` running a `check` while `.reg/config` does not say `verify: enabled`.
- A record, config or hook payload that makes reg write or delete files outside the repository
  (or outside the agent config directory for `reg setup`).
- `reg setup` replacing a file or hook entry it did not create without `--force`.
- The hook leaking file contents it was not asked to deliver.

`reg verify` runs repository-supplied shell commands by design. Treat enabling it like running the
repository's own scripts: do it only for repositories you trust, and not in CI on untrusted pull
requests.
