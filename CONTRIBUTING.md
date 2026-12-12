# Contributing

Issues and pull requests are welcome. A bug report that reg mishandled a real repository is the
most useful kind: say what you ran, what you expected and what reg printed.

## Before you change code

Chesterton keeps its own reasoning in its own registry. Before editing a file, read what governs it:

```bash
python3 reg.py query --file reglib/store.py
```

If your change contradicts a record, either follow the record or change it in the same pull
request (`reg set`, or a new record that supersedes it) and say why. A durable fact your change
introduces (a fallback, an assumption, a decision with a real alternative) goes in with
`reg new`, not in a comment block or a notes file.

## Running the checks

reg needs nothing beyond Python 3.10+ and the standard library. The suites are shell scripts:

```bash
tests/run_suites.sh                 # every suite, in parallel
bash tests/test_reg_records.sh      # one suite
python3 reg.py lint                 # the blocking registry gate
```

`tests/test_reg_wheel.sh` also needs [uv](https://docs.astral.sh/uv/), and `tests/test_reg_mcp.sh`
runs its client half only where python3 can `import mcp` (`pip install 'mcp>=2.3,<3'`). `pre-commit install`
wires the same gates this repository's CI runs.

## Pull requests

- Keep a pull request to one change. Releases are cut by the maintainer: every merged change ships
  as its own patch release, so you do not need to bump the version or edit `CHANGELOG.md`.
- Add or extend a test for any behaviour you change; the suites pin behaviour, not
  implementation.
- reg stays stdlib-only and runs on Python 3.10. The one dependency is the MCP SDK, opt-in through
  the `mcp` extra and imported only by `reg mcp`. Another dependency or a newer floor is a
  decision, not a side effect, and needs an issue first.

## Licence

By contributing you agree that your contribution is licensed under the
[Apache License 2.0](LICENSE), as section 5 of that licence states.
