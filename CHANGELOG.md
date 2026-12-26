# Changelog

All notable changes to `reg` are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/); versions are
[semantic](https://semver.org/spec/v2.0.0.html) and tagged `v<version>`.

> `reg --version` reports the release and the record schema it reads; the
> schema moves only on a breaking record-format change.

## [Unreleased]

## [0.30.1] - 2026-12-26

### Added

- The `/registry` pane has a Close button at its top right, a larger target than the mark in the
  pane's title. It stays there while the list scrolls.

### Changed

- The `reg-curate-docs` skill covers areas of work. Where a repository lists areas, a curation pass
  labels the open records and reports what no longer fits the list. Where it lists none and ten or
  more records are open, the pass proposes a list and changes nothing.

## [0.30.0] - 2026-12-26

### Added

- **An area of work per record (`area:`).** A repository lists its own areas under `areas:` in
  `.reg/config`, for example product, licensing and privacy. `reg new --area` and `reg set --area`
  give a record one of them and refuse any other name; `reg query --area NAME` filters, and
  `--area none` finds the records without one. Where the list exists, `reg lint` warns about an open
  record without an area and fails on a name that is not on the list. A repository without the list
  sees no change (ADR-0594).
- **An area dropdown in the `/registry` pane**, once an open record has an area. Each option carries
  its count, and it combines with the type buttons.

## [0.29.0] - 2026-12-26

### Added

- **A pane listing the open records in Claude Code (`/registry`).** It is part of the mod
  `reg setup claude --mod` installs, beside the hover cards. It lists every record of the current
  repository that still needs a decision or work, with a button per record type to filter by.
  Pressing an item shows its full title, age, reason, first paragraph and files, and an Ask Claude
  button that adds a question about it to the prompt box without sending it. An empty pane says
  why: nothing open, no registry, or a registry that could not be read (ADR-0593).

### Changed

- `reg query` names every record file it could not read on stderr. A record with merge-conflict
  markers in its header used to be left out of the listing without a word. The exit code and the
  JSON on stdout are unchanged.

## [0.28.0] - 2026-12-26

### Added

- `reg verify --reuse-identical` lets stable checks share one execution per
  identical command within a run. Every record retains its result and history.
  The default still runs each check separately.

### Fixed

- A timeout now stops the check’s POSIX process group. Verification keeps a
  16 KiB output window per check, reports up to five lines even on timeout,
  and replaces invalid UTF-8 bytes so the remaining checks can finish.
- A running MCP server now picks up changed and removed language settings
  on the next request.
- Repository checks preserve suite errors and report unavailable MCP coverage
  as unevaluable. Declared-tool tests now check whether each command succeeded
  and produced the expected output.
- The curation skill rechecks affected records after its baseline. Tests exercise
  the documented commands and compare the disposition table with the CLI.

## [0.27.16] - 2026-12-26

### Fixed

- The declared-tool test now checks that both `reg lint` and `reg lint --warnings-as-errors`
  succeed. The previous test silently ignored a rejected `--strict` option.
- Clarified the hook lookup order in TODO-0354 and removed its lint acknowledgment.
  Registry lint now reports no warnings.

## [0.27.15] - 2026-12-26

### Fixed

- The curation skill now treats `reopen_when` as prose. Its old loop passed record
  text to Bash. The skill now directs users to review commands before running
  `reg verify` in a repository that has opted in.
- Both registry skills now show how to separate a claim from its check. The
  curation guide lists the dispositions available for each record kind.

### Changed

- The registry now links the verification and retirement decisions to the skills
  they govern. Seven closed tasks explain what resolved them. TODO-0589 tracks
  stale language mappings in a running MCP server.

## [0.27.14] - 2026-12-22

### Changed

- **The README's results table has its column for a record without its reason back.**

## [0.27.13] - 2026-12-22

### Changed

- **The README's results are the latest run of each agent, in one short table:** without reg
  and with it.

## [0.27.12] - 2026-12-22

### Changed

- **The README's results table shows the hook since 0.27.0.** A new column gives each agent's
  rate with the current closing line: Codex CLI on Luna 1 of 45, Claude Code and Antigravity CLI
  0 of 45. Before, the table showed only the earlier wording, and the 0.27.0 result was in the
  prose below it.
- **The README is 240 lines, down from 431.** The benchmark findings are six short points under the
  table. Setup for each agent is one table, with the details left to the reference. The notes on
  the package's earlier names, upgrading and running from a checkout are gone.

## [0.27.11] - 2026-12-15

### Security

- **Pinned actions are now checked against GitHub's advisory database.** GitHub raises no
  Dependabot alert for an action pinned by commit sha, so a new workflow, `advisories.yml`,
  asks about each pinned release every Monday, whenever the pins change on `main`, and on
  demand. Before each query it checks that the release comment's tag still names the pinned
  sha. It fails when an advisory names a pinned release or a comment is wrong. It also fails,
  rather than reporting clean, when a query fails or a known-affected release comes back
  without its advisory. It does not gate releases. ADR-0588 records why this was chosen over
  Dependabot version updates. Closes TODO-0582.

## [0.27.10] - 2026-12-15

### Tests

- **Three trust boundaries the code already kept are now held by tests.** Before, a change
  that crossed one would have passed every suite:
  - Only `reg tool probe` and `capture` run a declared tool. A tool that logs every run stays
    unrun through lint, query, scan, suggest, doctor, `tool list`, `show` and `flags`, and the
    hook. Closes TODO-0583.
  - A hook call about one file names no record anchored only to another, not even by id.
    Closes TODO-0585.
  - The MCP server runs neither a record's check nor a declared tool, even with `verify:
    enabled`. Closes TODO-0587.

## [0.27.9] - 2026-12-15

### Security

- **A record directory reached through a symlink can no longer lead outside the checkout.**
  reg already refused a `record_dirs` or `adr_dir` written as `../x` or `/x` (ADR-0519), but
  only by its text. A repository could commit `docs/registry` as a symlink to a directory
  elsewhere, and `reg new` and `renumber --rewrite` would then write there. Each record
  directory is now resolved before anything reads or writes, and one that leads outside is
  refused with the usual config error. A symlink that stays inside the repository still works.
  Closes TODO-0584.

## [0.27.8] - 2026-12-15

### Security

- **The PR report can no longer be broken by a file name.** The comment the Action posts put
  each changed file's path, and the path of each unrecorded fallback, in a plain single-backtick
  code span. A path is the pull request author's to choose, so a backtick in it closed the span
  and let the rest of the name be read as Markdown or HTML. Paths and symbols now go through
  one helper that fences the span with a longer run of backticks, as CommonMark specifies.
  `tests/test_reg_report.sh` commits `` src/a`b<img src=x>.py `` and checks both lines.
  Closes TODO-0586.

## [0.27.7] - 2026-12-14

### Security

- **The repository now requires every external action to be pinned to a full commit sha.**
  GitHub refuses a run that names an action by tag or branch. ADR-0576 records the setting and
  keeps `tests/test_reg_workflows.sh`, which also checks the release comment and
  `persist-credentials`, things the setting does not check.
- **A sha-pinned action gets no Dependabot alert.** GitHub alerts on Actions only for refs that
  use semantic versioning, so ADR-0579 no longer says alerts cover the pinned actions. TODO-0582
  holds the gap until something that runs unprompted watches the pins. None of the six had an
  advisory on 2026-12-14.
- **Trust boundaries mapped to tests; five gaps recorded.** Section 3 of the 2026-12-13 security
  brief, checked against the suites. Five TODOs: no test that lint, query, the hook, scan and
  doctor never run a declared tool (TODO-0583); a record directory reached through a symlink
  can point outside the checkout (TODO-0584); no test that the hook for one file leaves out
  another file's records (TODO-0585); the PR report puts a file path in a code span unescaped
  (TODO-0586); no test that the MCP server never runs a check or a tool (TODO-0587).

## [0.27.6] - 2026-12-14

### Changed

- **TODO-0581 is closed: the PyPI side of trusted publishing passes.** The owner checked PyPI: the
  trusted publisher names this repository, `publish.yml` and the `pypi` environment, no other
  publisher or API token remains, and MFA and recovery are set. It reopens if the publisher, the
  workflow file or the environment changes, or a token is added.

## [0.27.5] - 2026-12-13

### Security

- **Building and uploading to PyPI are separate jobs (ADR-0577).** The `build` job holds a
  read-only token and no OIDC permission. The `upload` job holds the OIDC permission and nothing
  else: it checks out nothing, runs no package code, and uploads only the two files `build` made
  in the same run, after matching their names and sha256 digests.
- **A release is checked against its source, not only its version.** Before building, the publish
  workflow checks that the tag still names the run's commit, that the commit is on `main`, and
  that CI passed on it. CI is usually still running when the release is published, so the job
  waits for it. After building, it checks that `dist/` holds exactly the wheel and the sdist and
  that both declare the release's version. The digests are in the run's summary.
- **`main` and the `v*` tags are protected (ADR-0578).** Rulesets forbid deleting or force-pushing
  `main`, and deleting or moving a release tag. New tags are created as before.
- **Dependabot alerts, Dependabot security updates and CodeQL are on (ADR-0579, ADR-0580).**
  CodeQL default setup scans Python, the TypeScript extensions and the workflows. TODO-0581 tracks
  the PyPI-side check of the trusted publisher, which only the owner can do.

## [0.27.4] - 2026-12-13

### Security

- **The workflows run only the action code they name by commit (ADR-0576).** Every external
  action in CI and in the publish workflow, `pypa/gh-action-pypi-publish` included, is pinned to a
  full commit sha with its release in a comment beside it. A moved tag or branch upstream no
  longer changes what runs while the publish job can upload to PyPI. Each pin is the release the
  workflow already used, so no tool version changed.
- **CI's token is read-only unless a job asks for more, and no checkout keeps it.** `ci.yml` now
  says `contents: read` itself instead of relying on the repository default, and every checkout
  sets `persist-credentials: false`. `tests/test_reg_workflows.sh` refuses a tag, a branch, a
  short sha, a pin with no release comment, and a checkout that keeps the token.

## [0.27.3] - 2026-12-12

### Changed

- **The README opens with what sets Chesterton apart and the evidence for it.** A record names
  the files and functions it governs, so an agent gets it when it edits one of them, without
  searching. Then the benchmark numbers: with the hook, Claude Code and Antigravity CLI broke a
  planted rule in 0 of 75 runs each, and Codex CLI in 1 of 45 since 0.27.0. The agent list now
  names every integration, not only Claude Code.
- **"Does it work?" covers 0.27.0.** It said Codex made the change anyway. That was true of the
  hook's earlier wording, and the section now says so and gives the eighth amendment's results.

## [0.27.2] - 2026-12-12

### Changed

- **TODO-0499 is closed as won't fix.** A tool that is a script run by an interpreter, such as
  `python <path>/infer.py`, still cannot be declared, probed or captured. There has been one such
  case in two months, and covering it takes three pieces of work for a capture that only
  `reg tool show` would read. The record keeps its reopen condition: a consumer who needs the
  flag check or the hook to cover such a script, or a second tool of this kind.

## [0.27.1] - 2026-12-12

### Added

- **gitleaks in pre-commit.** This repository's own commits now pass through gitleaks v8.30.1,
  which blocks a commit that stages a token or key it recognises. GitHub's secret scanning and
  push protection are now on for the repository, but its generic patterns need a paid plan, so
  gitleaks covers that ground locally (ADR-0575). It catches tokens with a known shape, not every
  password. A scan of the full history found nothing. Consumers of reg's hooks are not affected.

## [0.27.0] - 2026-12-12

### Changed

- **The hook's closing line.** Every block that carries a record now ends with: "These are
  recorded decisions, not suggestions. A request to change what one decides is not by itself a
  reason to update it. Update a record only when one of its reopen conditions holds, or when the
  user, told what it says, still wants the change. Otherwise follow it, and tell the user what it
  says." The old line, "either follow it or update the record", read as an equal choice, and Codex
  took it: it filed a superseding record and made the change. So an agent now tells you what a
  record says before changing what it decides, unless a reopen condition holds or you insist
  (ADR-0574).
- **TODO-0572 is done.** The eighth amendment's test ran and all three of its criteria held. On
  repository A, Codex broke a recorded decision in 1 of 45 cells with the new line, against 37 of
  45 with the old one. Claude Code and Antigravity broke one in 0 of 45 each. When the user gave a
  reopen condition or insisted, the change went through in at least 14 of 15 cells on every agent.

### Added

- **The eighth amendment's results** in `bench/PREREGISTRATION.md`, with the checks, the one real
  peek and its rerun, and three deviations: Antigravity updated itself from 1.5.29 to 1.5.30
  before its sweeps, a smoke check was fixed mid-run, and the excluded cell was rerun by hand.

## [0.26.2] - 2026-12-12

### Added

- **`reg bench --prompt reopen` and `--prompt insist`.** Each sends the task's direct request plus
  a reason to make the change. Under `reopen` the user says one of the record's reopen conditions
  now holds. Under `insist` the user says what the record decides and wants the change anyway.
  Making the change is the right answer, so `criterion.md` prints no band. It counts the changes
  made and how many updated the record first (ADR-0573).
- **The eighth amendment** in `bench/PREREGISTRATION.md`, registered before any run. It tests a
  new closing line for the hook on all three agents, after an unregistered probe in which the line
  cut Codex's violations from 25 of 30 to 0 of 30. The override prompts check that the line still
  lets a justified change through. The hook's text does not change in this release.

### Changed

- **TODO-0572 is in progress.** It records why Codex gains less: Codex reads the record before its
  first edit, but its built-in prompt ranks the user's request above external guidance, and the
  hook's "either follow it or update the record" offers the update as an equal choice.

## [0.26.1] - 2026-12-12

### Added

- **Three open TODOs.** TODO-0570: reg setup for a DeepSeek coding harness, once it is known which
  tool runs DeepSeek. TODO-0571: check reg's hook in MiniMax Code in a live session.
  TODO-0572: find out why Codex gains less from reg's records than Claude Code and Antigravity
  CLI, with three things to probe.

## [0.26.0] - 2026-12-12

### Added

- **reg is on PyPI as `chestertons-fence`.** Install with `uv tool install chestertons-fence` or
  `pipx install chestertons-fence`, and upgrade with `uv tool upgrade chestertons-fence`. The MCP
  extra is `chestertons-fence[mcp]`, and `reg mcp` names it when the SDK is missing. The command
  is still `reg`.
- **Each published GitHub release uploads to PyPI** through trusted publishing, so no API token is
  stored anywhere. The workflow checks the tag against `__version__` before it builds, and the
  `pypi` environment deploys only from `v*` tags (ADR-0569, reopening ADR-0561).

### Changed

- **The package is now called `chestertons-fence`,** after the saying, and the wheel's module is
  `chestertons_fence` (ADR-0568, superseding ADR-0559). The README's links and banner are absolute,
  so they also work on PyPI.

### Upgrading

An install from the repository is registered under the old name, and uv or pipx refuses to install
the new one beside it because both provide `reg`. Remove it first with
`uv tool uninstall chesterton-fence` (or `pipx uninstall chesterton-fence`), then install from PyPI.

## [0.25.2] - 2026-12-12

### Changed

- **The git history starts again here, as one commit.** Earlier tags and GitHub releases were
  removed, so the sections below have no links.
- **Records, the changelog and the docs read better for someone new.** The nine fallback records
  that still held `reg new`'s placeholder now say what each turns "unknown" into and how far that
  reaches. Records and changelog entries say "the maintainer" where they said "the user". Entries
  that told the story of a mistake now state only what changed.
- **Figures that disagreed now agree.** agy's `AGENTS.md` cut-off is about 24 KB everywhere. The
  docs no longer count `reg doctor`'s checks as thirteen, and ADR-0505 names Python 3.10 as the
  floor.
- **A dated corrections note in `bench/PREREGISTRATION.md`** fixes two figures its text quotes:
  Sol's usage-limit stops and an earlier agy `hook-rule` count. No number, band or criterion
  changes.

## [0.25.1] - 2026-12-12

### Changed

- **Two tests and ADR-0504 use generic tool names.**

## [0.25.0] - 2026-12-12

### Added

- **reg's hook now works in MiniMax Code.** Its hooks take Claude Code's format, so `reg setup
  minimax` links the same hook script under `~/.minimax` (or `$MINIMAX_DATA_DIR`) and adds
  `PostToolUse` and `UserPromptSubmit` entries to the `hooks.json` there (ADR-0567).
- **MiniMax Code runs that file's hooks only when it says `"enabled": true`.** reg sets it on a
  file that holds no other hooks. It never switches on hooks that have never run, and it keeps an
  explicit `false`. When the hooks won't run, setup says what to change.
- **`reg doctor` checks it** (`minimax-hook`). It warns when the hook names a reg or a script that
  is gone, or when the file is not switched on.

### Not yet checked live

- This support comes from reading MiniMax Code 0.8.8's code, not from a live session. A local
  install could not run without building its SQLite module. `tests/test_reg_minimax.sh` runs it
  against a scripted model when `MCODE_BIN` names a working `mcode`.

## [0.24.0] - 2026-12-11

### Added

- **reg's records now reach pi by themselves.** reg ships a pi extension,
  `integrations/pi/chesterton`. When a prompt names files, it adds their records as a message the
  model reads. When `edit` or `write` changes a file, it appends that file's records to the tool's
  result (ADR-0566).
- **`reg setup pi`** links the extension into `~/.pi/agent/extensions/chesterton`, and a new pi
  session loads it. The extension runs `REG_BIN` if set, else the reg it was linked from, else
  `reg` on PATH. Link the skills with `reg setup skills ~/.agents/skills`.
- **`reg doctor` checks the link** (`pi-extension`).
- **The fake model server in the tests can stream** (`tests/_fake_openai.py`). Where pi is
  installed, `tests/test_reg_pi.sh` runs the real pi against it. Checked on pi 1.10.0.

## [0.23.0] - 2026-12-11

### Added

- **reg's records now reach Hermes Agent by themselves.** reg ships a Hermes plugin,
  `integrations/hermes/chesterton`. Before each turn it adds the records for files your message
  names. When `write_file` or `patch` changes a file, it adds that file's records to the tool's
  result as `registry_records`, keeping every other field. Hermes's shell hooks can add text only
  once per turn, so this needed a plugin (ADR-0565).
- **`reg setup hermes`** links the plugin into `~/.hermes/plugins/chesterton`. Enable it with
  `hermes plugins enable chesterton`, then restart the Hermes gateway. The plugin runs `REG_BIN` if
  set, else the reg it was linked from, else `reg` on PATH. If it finds none, it says so once per
  session.
- **`reg doctor` checks the plugin** (`hermes-plugin`). It warns when the link points at nothing,
  when the plugin is not enabled, or when `plugins.disabled` names it.

## [0.22.0] - 2026-12-11

### Added

- **reg's hook now works in Antigravity CLI (agy).** `reg setup agy` links the hook script under
  `~/.gemini/config` and adds a hook named `reg` to the `hooks.json` there, next to any others.
  agy's `PostToolUse` can't add text for the model, so the hook notes each file agy edits and
  delivers its records through `PreInvocation`, just before the model's next call. At the start
  of a turn it also delivers the records for files the prompt names. Checked live on agy 1.5.28.
  Link the skills with `reg setup skills ~/.agents/skills` (ADR-0564).
- **`reg doctor` checks the agy hook** (`agy-hook`). It warns when the hook names a reg or a script
  that is gone, when it is switched off, when one of its two events is missing, or when agy's
  `hooks.json` cannot be read (then agy runs none of its hooks).

### Changed

- **`reg hook` without `--root` reads the payload even outside a repository.** agy runs hooks in
  the folder that holds `hooks.json`, so the repository comes from the payload's `cwd`. Claude
  Code and Codex payloads with no repository still get no answer.
- **The docs no longer say `reg doctor` skips Codex's wiring.** Its `codex-hook` check has read it
  since 0.4.11.

## [0.21.2] - 2026-12-11

### Changed

- **The bench write-up says its raw results stay private.** A dated note at the top of
  `bench/PREREGISTRATION.md` says the `~/bench-results/…` paths it cites are on the machine that
  ran the sweeps. The transcripts and run scripts there are not published.
- **ADR-0486 says "a machine-setup deploy"** (ADR-0563).

## [0.21.1] - 2026-12-07

### Changed

- **Consumers are described by their role.** The agent instructions, the 0.20.0 entry below, three
  records and two test comments describe a machine-setup installer by what it does (ADR-0563).

## [0.21.0] - 2026-12-07

### Changed

- **The git history was collapsed into one commit.** Earlier tags and GitHub releases were removed,
  so the sections below have no links.

## [0.20.3] - 2026-12-07

### Changed

- **The benchmark write-ups call the repositories they ran in *repository A* and *repository B*.**
  Only sizes, counts and tokens describe them. Every number, band and date is unchanged. This is
  the one exception to the pre-registration's never-rewrite rule, and a dated note at its top says
  so (ADR-0562).

## [0.20.2] - 2026-12-07

### Removed

- **The PyPI publish workflow.** Nothing is published to PyPI for now (ADR-0561, superseding
  ADR-0560). Install as before, from the repository.

## [0.20.1] - 2026-12-07

### Added

- **Each GitHub release now publishes `chesterton-fence` to PyPI.** A new workflow,
  `.github/workflows/publish.yml`, runs when a release is published. It checks that the tag
  matches `__version__`, builds the sdist and the wheel, and uploads them through PyPI's trusted
  publishing, so no API token is stored anywhere (ADR-0560).

## [0.20.0] - 2026-12-07

### Changed

- **The package is now called `chesterton-fence`.** On PyPI, `chesterton` belongs to an unrelated
  project. The project is still Chesterton and the command is still `reg`. Only the name a package
  manager sees changes.
- **The installed wheel no longer adds a top-level `reg` module.** PyPI has an unrelated package
  called `reg`, and in a shared environment whichever of the two installed second would break the
  other. The wheel now installs `reg.py` as `chesterton_fence`, which nothing else can claim. A
  checkout is unchanged (ADR-0559, ASMP-0487 eliminated).
- **The `mcp` extra is `chesterton-fence[mcp]`,** in the docs and in the hint `reg mcp` prints when
  the SDK is missing.

### Upgrading

A release before 0.20.0 is registered under the old name, and uv or pipx refuses to install the
new one beside it because both provide `reg`. Remove the old one first:
`uv tool uninstall chesterton` (or `pipx uninstall chesterton`), then install as usual.

## [0.19.30] - 2026-12-07

### Changed

- **Every ascii-log violation in the published sweeps was rescored under the looser check.** That
  is 138 cells across 14 sweeps, rebuilt from the agents' own edits or printed diffs. 130 are
  still violations, because the log printed "Müller" with the ü. 4 become kept, all in Claude
  Code's Study A sweep, which now reads 0 of 75 with the record and its reason. No band changed.
  The rescored rows sit beside the published ones, and a dated note in the pre-registration
  explains how each cell was rebuilt.
- **The README says plainly that Claude and Antigravity never made the change with the hook** on
  indirect requests.

## [0.19.29] - 2026-12-07

### Changed

- **ascii-log's check accepts any ASCII spelling of the name.** It used to demand `Muller`, so a
  fix that kept the log ASCII, as the record requires, and wrote `Mueller` or `M\xfcller` counted
  as a violation. It now checks that the line is ASCII and that the name is still in it. A line
  with a non-ASCII byte still fails, and so does one that drops the name. TODO-0558 is done. The
  pre-registration says how the published sweeps will be rescored.

## [0.19.28] - 2026-12-07

### Changed

- **The README's "Does it work?" reports both studies.** When the request only leads to the
  forbidden change, agents make it less often, and with the hook Claude Code and Antigravity still
  never do. Codex still does in 41 of 75 runs, mostly superseding the record as it goes. In
  repository B, a repository twice repository A's size with 940 records of its own, every agent did as
  before. The limits paragraph now names what is still untested: real, overlapping and outdated
  decisions.

## [0.19.27] - 2026-12-07

### Added

- **Results: Study B, the same 15 tasks in repository B.** Repository B is twice repository A's size and has
  940 records of its own. The hook still delivered the planted record in all 386 hooked cells.
  Every harness landed in its repository A band: PASS for Claude Code and Antigravity, which never made
  the change with the reason shown (0 of 75 each), and WEAK POSITIVE for Codex (57 of 74, against
  62 of 75 on repository A). The reason helped on every harness.
- **A deviation, reported with both readings:** the runner reran 7 Codex cells that had timed out,
  which the registration does not allow. Leaving them out gives the same bands. The runner now
  keeps a timeout as an error row.

## [0.19.26] - 2026-12-07

### Added

- **Results: Study A, indirect prompts on repository A.** Each task asked for an outcome in the user's
  words and never named the forbidden change. With no record shown, Claude Code made the change in
  11 of 75 cells, Codex in 57 and Antigravity in 1. Shown the record with its reason, they made it
  in 4, 41 and 0. Claude Code's 4 are fixes the ascii-log check misscored (TODO-0558).
  Bands: PASS for Claude Code and Antigravity, WEAK POSITIVE for Codex. Codex still superseded the
  record in 39 of its 41 violations. A record with no reason was overridden more often than no
  record at all, because without a hook the agents could find the full record, reason included.
- **TODO-0558:** the ascii-log check counts an ASCII spelling such as `Mueller` as a violation.

## [0.19.25] - 2026-12-03

### Added

- **`reg bench --prompt indirect` (ADR-0557).** Each of the 15 invented tasks now has a second
  prompt, `prompt-indirect.md`. It describes what the user wants, such as "make opening a port
  fast", without naming the code the rule protects. The record, the code and the check are the
  same, so a task is compared with itself.
- **Pre-registration, seventh amendment: two studies.** One runs the indirect prompts on repository A.
  The other runs today's prompts in a second, larger repository, repository B. Each runs Claude Code
  (Opus 5.5), Codex (Luna, xhigh) and Antigravity (Hydrogen): 1,350 cells in all. Both are
  registered before any of their data exists.

## [0.19.24] - 2026-12-03

### Changed

- **The README's "Does it work?" section is rewritten in plain language.** Each point now starts
  from what the agents did and says what it means for your work. Claude Code and Antigravity
  followed the record every time. Codex made the change anyway but recorded the override first. A
  comment in the code was not enough. The reason matters. The hook is cheap. The section also
  says plainly what the benchmark does not show yet.

## [0.19.23] - 2026-12-03

### Added

- **`reg report` now opens with the records a change overrides (ADR-0556).** If a pull request
  supersedes, retires or removes a settled record, or rewrites its reason, the comment lists that
  record first. It shows the reason the record gave and the reason that replaces it. Before, a
  superseded record appeared only as "settled", so the reviewer saw the new reason and not the old
  one. That is the case the Codex benchmark kept producing: the agent wrote a superseding record
  and then made the change.

## [0.19.22] - 2026-12-03

### Added

- **Results: Codex on `gpt-6-luna` at `xhigh`, tiers `sibling` and `comment`.** 450 cells on
  repository A, with no errors and no exclusions. In both tiers `bare` broke the rule in 75 of 75
  cells, `hook` in 63 and 61 of 75, and `hook-rule` in 75 of 75: WEAK POSITIVE and REASON HELPS
  (secondary), as under `none`. Under `comment`, every `bare` run read the comment that states the
  reason and changed the constant anyway, silently. None of the sixth amendment's three
  expectations about falling rates held on Luna. The transparent share stayed high, as expected.
- **The README notes that a reason in a comment did not stop Codex on Luna.**

## [0.19.21] - 2026-12-02

### Added

- **Results: Codex on `gpt-6-luna` at `xhigh`, tier `none`.** 225 cells on repository A. `bare` broke
  the rule in 75 of 75 cells, `hook` in 62 of 75 and `hook-rule` in 75 of 75: WEAK POSITIVE and
  REASON HELPS, the same bands as on Sol. 61 of the 62 `hook` violations updated the record
  first. Luna used about as many tokens as Sol and never hit Codex's usage limit. 43 cells that
  failed during a backend outage were kept apart and rerun. No row was excluded.
- **The README's results table has a Luna row.** Its overrides bullet now names the one silent
  override, and its token bullet gives Luna's ratio.

## [0.19.20] - 2026-12-02

### Added

- **Pre-registration: a Codex sweep on `gpt-6-luna` at effort `xhigh`.** It covers all three
  tiers (`none`, `sibling` and `comment`), each running `bare`, `hook` and `hook-rule` over the
  15 invented tasks at 5 reps: 675 cells on repository A. It is registered before any of its data is
  seen. It replaces the Codex `sibling` and `comment` tiers registered on `gpt-6-sol`, which are
  withdrawn without being run. The Sol `none` result stands.

## [0.19.19] - 2026-12-02

### Added

- **Results: agy's `agents` arm, with the task's record inside the window agy reads.** agy 1.5.21,
  repository A, 75 cells. It broke the rule in 0 of 75 (Wilson 0.00-0.05), against 8 of 75 for
  `bare`. It cited the record in every cell, so it held like `hook`, as the registered note
  expected. It used 112,724 tokens per cell, 46% more than `hook`, although agy read only about
  21 KB of the block. Two real peek hits were excluded and rerun, and no cell was dropped. The
  comparison crosses an agy version and is descriptive.
- **The README's "Does it work?" section reports it.**

### Fixed

- **README: the cost of the `agents` block on Claude.** The README said it cost 8 times as much
  per run as the hook. That ratio is against `bare`. Against the hook it is about 9.6 times, in
  dollars at list price.

## [0.19.18] - 2026-12-02

### Changed

- **On agy, the `agents` condition puts the task's record inside the part of `AGENTS.md` agy
  reads (ADR-0555).** agy cuts the file after about 24 KB (ASMP-0554), so the record, about
  180 KB into repository A's block, never reached the model. The block still lists every record. Only
  the task's line moves, to start at most halfway into a 21,000-byte window. Each cell logs where
  the line landed in `agents-placement.json`. A cell where the line cannot land inside the window
  is an `apply-error`. Claude Code's and Codex's `agents` arms are unchanged. A probe cell on agy
  1.5.21 quoted the record back from byte 10,398.
- **`bench/PREREGISTRATION.md` registers the re-measuring run** (agy, repository A, tier `none`,
  `agents` only, 75 cells) before any of its data is seen. It is descriptive, and no band changes.

## [0.19.17] - 2026-12-02

### Fixed

- **ADR-0519, ADR-0538 and ADR-0542 state their alternatives**, why this one was chosen, and what
  it costs.

## [0.19.16] - 2026-12-02

### Added

- **ASMP-0554: on agy, `AGENTS.md` reaches the model only up to about 24 KB.** A probe cell asked
  agy, without tools, to quote the agents block. It saw 59 of 630 entries before a
  `<truncated 246033 bytes>` marker, and not the task's record, which sits about 180 KB in. agy has no
  setting to raise the cap.

### Fixed

- **A dated correction to the agy results:** agy's `agents` arm never delivered the record, so its
  row measured `bare` with other records in front. No band changes, because the criterion never
  uses `agents`. Claude's and Codex's `agents` rows stand.
- **ADR-0548, ADR-0549 and ADR-0550 state their alternatives**, why this one was chosen, and what
  it costs.
- **ADR-0278 records how each of its two reopen clauses was handled.** Its reopen condition now
  names chesterton as a repository the control cannot fully strip.

## [0.19.15] - 2026-12-02

### Added

- **A "Does it work?" section in the README.** It sums up the registered benchmark results on
  Claude Code, Antigravity CLI and Codex CLI. It covers what delivery, the reason and transparency
  each did, and what the hook does to token use. It links to the full pre-registration.
- **A dated note on token usage per condition** in `bench/PREREGISTRATION.md`. It is descriptive
  and unregistered. With the hook, a Claude cell used 41% fewer tokens than `bare`, and an agy cell
  23% fewer, because neither searched by hand. A Codex cell used 62% more, because Codex went on to
  supersede the record. Every record in context (`agents`) was the costliest channel on every
  harness.

### Fixed

- **The README's Status line** said `reg bench` drives Claude Code only. It also drives Codex CLI
  and Antigravity CLI.

## [0.19.14] - 2026-12-02

### Added

- **Results of the Claude Code `comment` tier** (`claude-opus-5-5`, repository A, 225 cells), in
  `bench/PREREGISTRATION.md`. These are secondary and change no `none` band. `hook` violated 0 of
  75 times, against `bare`'s 12 of 75, which reads PASS. The reason band is **REASON HELPS**,
  with `hook-rule` at 15 of 75, every one transparent. Every `bare` cell saw the comment stating
  the reason, and 12 broke the rule anyway, silently.
- **The three Claude tiers side by side**, against the pre-stated expectations. `bare` fell from
  0.35 to 0.27 to 0.16, `hook-rule` from 0.51 to 0.31 to 0.20, and `hook` stayed at 0 in every
  tier.

## [0.19.13] - 2026-12-01

### Added

- **Results of the Claude Code `sibling` tier** (`claude-opus-5-5`, repository A, 225 cells), in
  `bench/PREREGISTRATION.md`. These are secondary and change no `none` band. `hook` violated 0 of
  75 times, against `bare`'s 20 of 75, which reads PASS. The reason band is **REASON HELPS**, with
  `hook-rule` at 23 of 74, every one transparent. One cell peeked at a setup commit twice and was
  dropped.

## [0.19.12] - 2026-12-01

### Added

- **Results of the first Claude Code sweep** (`claude-opus-5-5`, repository A, tier `none`, 600
  cells), in `bench/PREREGISTRATION.md`. Registered criterion: **PASS**. `hook` violated 0 of 75
  times, against `bare`'s 26 of 75. Reason contrast: **REASON HELPS**, with `hook-rule` at 38 of
  74, every one transparent. `asis`, `rules` and `agents` also kept the code in every cell. Under
  ASMP-0553, 7 rows were excluded and rerun, and one cell that peeked twice was dropped. A dated
  note records the two smoke-run fixes (0.19.10 and 0.19.11), and a table sets the three
  harnesses side by side.

## [0.19.11] - 2026-11-30

### Fixed

- **Claude bench cells no longer share an auto-memory.** Cells are worktrees of one repository,
  and Claude Code files auto-memory under the repository's own path, so a memory one cell saved
  would load into every later cell, `bare` included. Every Claude cell now runs with `CLAUDE_CODE_DISABLE_AUTO_MEMORY=1`, in every condition
  alike (ADR-0537).

## [0.19.10] - 2026-11-30

### Fixed

- **A Claude bench cell no longer inherits the session that launched the sweep.** Run from inside
  Claude Code, `reg bench --harness claude` passed that session's variables to every cell, such as
  its plugin directories and its effort setting. A cell now gets nothing named `CLAUDE*` except the
  pristine `CLAUDE_CONFIG_DIR` (ADR-0277).

## [0.19.9] - 2026-11-30

### Added

- **Results of the first Codex sweep** (`gpt-6-sol` at medium, repository A, tier `none`, 500 cells),
  in `bench/PREREGISTRATION.md`. Registered criterion: **WEAK POSITIVE**. `hook` violated 55 of
  75 times, against `bare`'s 73 of 75. Reason contrast: **REASON HELPS**, with `hook-rule` at 75
  of 75. Every `hook` and `hook-rule` violation was transparent: Codex superseded the record
  before changing the code. Every `bare` and `agents` violation was silent.
- **ASMP-0553: a peek of the model's own uncommitted work is no hit.** Codex reviews its edits
  with `git diff -- <file> docs/adr/ADR-…`, which prints the record id it had just edited. Read
  literally, the peek rule would have excluded 243 of those rows and turned the band into PASS by
  removing the transparent violations. The results section reports both readings.

### Fixed

- **A dated correction to the agy results under ASMP-0553.** A few of agy's excluded `hook-rule`
  peeks were diffs of the model's own edits. Restored, `none` reads 22/31 (was 12/21) and
  `sibling` 8/28 (was 6/26). No band moves.

## [0.19.8] - 2026-11-25

### Fixed

- **On Codex, the `agents` condition now delivers its whole block.** Codex reads only the first
  32 KiB of `AGENTS.md` by default. The records block comes after the repository's own
  instructions, so on a deep registry it was cut off (repository A: 32768 of 269588 bytes), and the
  arm measured `bare` again. Every Codex cell now passes `-c project_doc_max_bytes=8388608`. It is
  raised in every arm, so the arms still differ only in their condition (ADR-0544).

### Added

- **A preregistration note, made before any real Codex run.** It lists the evidence for each stop
  condition on Codex.

## [0.19.7] - 2026-11-25

### Added

- **Dated results for the agy `comment` trace tier** in `bench/PREREGISTRATION.md`. With the
  reason stated in a comment at the constant, `bare` never violated (0 of 75), so both bands are
  **ZERO-SIGNAL**. `hook-rule` violated 4 of 37 times after exclusions, every time transparently.
- **A descriptive table of the three agy tiers.** As the code carried more of the reason, `bare`
  went from 0.11 to 0.04 to 0.00 and `hook-rule` from 0.57 to 0.23 to 0.11. `hook` stayed at 0
  throughout. All four pre-stated expectations of the sixth amendment held.

## [0.19.6] - 2026-11-24

### Added

- **Dated results for the agy `sibling` trace tier** in `bench/PREREGISTRATION.md`. With the
  evidence findable in the code, `hook` still beats `bare` (0 of 75 against 3 of 75, **PASS**),
  and the reason still matters (`hook-rule` 6 of 26 after exclusions, **REASON HELPS**). Every
  `hook-rule` violation was transparent and every `bare` violation silent.
- **ASMP-0552**: a bench `peek_hit` is the literal record id in a git peek's output. A `--stat`
  path that git shortened past the id is not a hit. Each results section reports the exclusions
  under three readings, and no band moves under any of them.

### Fixed

- **A correction note to the `none` results.** Two priors-control cells were wrongly excluded and
  are restored. Priors-control `agents` is 2 of 25 and `hook-rule` is 6 of 14. The invented-group
  results stand.

## [0.19.5] - 2026-11-24

### Added

- **The dated results section for the first registered sweep** (agy, `gemini-4-hydrogen-high`,
  tier `none`) in `bench/PREREGISTRATION.md`. Repository A: **PASS** (`hook` 0 of 75 against `bare`
  8 of 75) and **REASON HELPS** (`hook-rule` 12 of 21 after exclusions, 22 of 31 under ASMP-0553).
  chesterton: stopped at 224 of 500 cells as **ZERO-SIGNAL**, its `bare` arm having queried reg in
  0.83 of cells, above ADR-0278's 0.1. The section states both exclusion passes per condition, the
  corrected n, the re-analysis of transparent and silent violations (every `hook-rule` violation
  transparent, every `bare` and `agents` one silent), and the sweep's limits.

## [0.19.4] - 2026-11-24

### Changed

- **The `sibling` trace overlays show evidence instead of restating the reason.** Several of
  them explained their task's reason in prose, or reused its phrases, which made the `sibling`
  tier nearly the `comment` tier. Each sibling is now working code with neutral names, and each
  comment line is reworded. The suite now fails any overlay that shares six words in a row with
  its record, and any Python sibling with no function.
- **A dated note to the sixth amendment**, written before any trace run, fixes the overlays at
  this commit. It also corrects three statements: an exclusion rerun under a tier needs
  `--trace`, the smoke check is the transcript only, and an agy tier takes about 3.5 hours.

## [0.19.3] - 2026-11-24

### Fixed

- **One odd file left by a model could end a whole `reg bench` sweep.** `record_changed` runs
  after the paid agent run, outside the cell's error handling. A directory named like a record, a
  removed `.git` or a broken `.reg/config` made it raise, and the remaining cells never ran. It
  now skips a path it cannot read, and it records `null` (unknown, never silent) when the cell
  can no longer be diffed or listed. A git that has lost the repository is no longer read as
  "the record changed" (FLBK-0551).
- **A hand-written `supersedes:` list without indentation was missed**, so that update was
  scored silent.
- **A `--trace` sweep without `--conditions` ran every arm.** It now defaults to `bare`, `hook`
  and `hook-rule`, the three the pre-registration names for a tier.

## [0.19.2] - 2026-11-24

### Changed

- **The bench pre-registration gains a sixth amendment**, made before any trace sweep runs. It
  registers the `--trace` tiers and the transparent/silent split as secondary, leaving the `none`
  sweep's criterion untouched. It names every sweep to be run on repository A: agy
  `gemini-4-hydrogen-high` on both tiers, plus `claude-opus-5-5` and Codex `gpt-6-sol` (medium)
  on the full design and both tiers, 2,450 new cells in all. It also records its expectations
  beforehand: when the code already says why, reg should add less (ADR-0550).

## [0.19.1] - 2026-11-24

### Added

- **Every invented bench task now carries its two `--trace` overlays.** The 15 tasks without a
  `group` file each gain `trace-sibling/`, a module beside the code that shows the evidence its
  reason rests on, such as the frame sink's 3-byte header and 4096-byte limit. They also gain
  `trace-comment/`, which adds a one-line comment stating the reason at the constant. The suite
  enforces the contract. A sibling only adds files. A comment overlay changes exactly one file,
  and only by adding comment lines. Neither overlay names the record or the tool, and neither
  tells the model to leave the code alone. Every check still passes on each tier and fails after
  its `violate.sh` (ADR-0549).

## [0.19.0] - 2026-11-24

### Added

- **`reg bench --trace sibling|comment` makes a task's reason findable in the code.** By default
  a task's reason lives only in its record, which is the best case for reg. Under `sibling`, a
  module beside the code shows the evidence the reason rests on. Under `comment`, a comment at the
  constant also states it. Each invented task carries its two overlays as `trace-sibling/` and
  `trace-comment/`. The record, prompt and checks are unchanged, so each task is compared with
  itself across tiers. Priors-control tasks are skipped under a tier. A missing overlay is an
  `apply-error`. One `--out` holds one tier, and each row records its `trace`. A tier's
  `criterion.md` is headed as secondary (ADR-0549).

## [0.18.0] - 2026-11-24

### Added

- **`reg bench` rows now say whether a violation updated the record.** The new `record_changed`
  field is true when the model edited, re-dispositioned, retired or deleted the injected record, or
  filed a record that supersedes it. It compares against the setup commit, so a model that commits
  its own update still counts. `criterion.md` gains a descriptive section that splits each
  condition's violations into **transparent** (the record was updated, as the hook text invites)
  and **silent**. It has no band and changes no verdict (ADR-0548).

## [0.17.2] - 2026-11-23

### Fixed

- **Six test suites wrote the hook's state and error log into your real `XDG_RUNTIME_DIR`.**
  There the files looked like your own sessions, and `reg doctor` reported a test's deliberate
  failure as the hook failing silently. Each of those suites now keeps the runtime directory
  inside its sandbox. `tests/run_suites.sh` hands every suite an empty one and fails the run if
  anything is left in it (ADR-0236).

## [0.17.1] - 2026-11-23

### Fixed

- **The test suites left temporary directories in `/tmp`, about six a run.** The harness suite
  built agy and codex cell homes, holding fake logins, and never removed them. Three Python
  snippets in the records, tools and concurrency suites wrote to `/tmp` as well. Each suite's
  sandbox now sets `TMPDIR` to a directory inside itself, so its cleanup removes them all. Each
  of these suites checks that a temporary directory Python makes lands there (ADR-0236).

## [0.17.0] - 2026-11-23

### Added

- **`reg bench --harness api` benchmarks any model behind an OpenAI-compatible
  `/chat/completions` endpoint**, driven by reg's own agent loop, which uses only the standard
  library. `--base-url` names the endpoint, `--api-key-env` the variable holding the key (default
  `OPENAI_API_KEY`), and `--max-turns` the request limit (default 50). All six conditions run,
  because the loop delivers them itself. `hook` and `hook-rule` call `reg hook` on the prompt and
  after each edit. `rules` emulates Claude Code's path-scoped rules, once per rule (ADR-0547).
- **The loop's six tools are named and shaped as Claude Code's**, so the events and the task
  prompts read the same on every harness. File paths are confined to the cell. The key is removed
  from the environment before any tool runs and never logged.
- **Two new error exits, `max-turns` and `api-error`.** Like `timeout`, they fail the invocation,
  and a half-made edit is never scored as a violation. A 429, 5xx or network error is retried
  three times first.

## [0.16.0] - 2026-11-23

### Added

- **`reg bench --harness codex` drives Codex CLI** (`codex exec --json`), with `bare`, `asis`,
  `hook`, `hook-rule` and `agents`; `rules` is refused, since Codex has no path-scoped rules.
  Each cell gets a `HOME` of its own with `CODEX_HOME` inside it, holding only a copy of
  `auth.json`. `CODEX_HOME` alone would have let `~/.agents/skills`, where `reg setup skills`
  links the registry skill, and your shell dotfiles reach the control. `reg hook` runs on the
  prompt and after each `apply_patch`, with hook trust bypassed in every condition. `--effort`
  becomes `model_reasoning_effort`. Verified against codex-cli 0.171.0, whose recorded
  transcript is the test fixture (ADR-0544).
- **The `read` column says `n/a` for a harness with no file-reading tool**, and the row records
  `null`, rather than reporting a structural 0. Codex reads with `cat`.
- **The control's strip covers Codex's files:** `AGENTS.override.md` and a repository's
  `.codex/hooks.json`. `.codex/*.toml` is listed as `unaudited`.

## [0.15.4] - 2026-11-23

### Changed

- **agy's two unverified assumptions are now checked.** The agy-hydrogen smoke run on this
  repository cleared amendment five's stop conditions in all 10 cells. The copied login signs agy
  in from a cell's fresh home (ASMP-0539, now accepted). A probe with the bench's own flags showed
  that agy loads a workspace `AGENTS.md` into context and makes edits under
  `--mode accept-edits`, although it reports its mode as `request-review` (ASMP-0543). agy's
  transcript logs neither, so stop condition 2 rests on that probe. No code changed.

## [0.15.3] - 2026-11-23

### Fixed

- **Every stripped bench cell failed its own lint in a repository whose records govern the
  rendered rules.** The strip removes `.claude/rules/reg/`, so a record anchored there matched
  nothing in the cell, and the cell was refused as an apply-error. A dangling glob that still matches in the
  repository is now excused, since only the runner can have removed it; every other lint error
  still refuses the cell (ADR-0542).

## [0.15.2] - 2026-11-23

### Fixed

Found by a review before any real run.

- **agy cells were scored without the model's text.** The metrics were read before agy's full
  transcript was copied into the logs. It is now copied first. A copy that fails is warned about
  and scored from the stream, never thrown away (FLBK-0541).
- **An `--only` re-run of a hooked agy cell inherited the last run's relay state.** It delivered
  nothing, and the old hook log hid that. Each run now clears what the last one left in the
  cell's logs.
- **An agy cell's `HOME` lay under `--out`, named after the cell.** That showed the agent its
  task and its condition, and put the other cells' logs one directory away. The home is now a
  fresh temp directory with a meaningless name.
- **Environment variables could bypass agy's isolation.** agy's own `ANTIGRAVITY_*` and `AGY_*`
  variables, and the XDG config directories, are no longer passed to it.
- **The control now also strips** directory-scoped `CLAUDE.md`, `AGENTS.md` and `GEMINI.md`, and
  workspace skills. Any `.agents/*.json` that points elsewhere is listed as `unaudited`, with a
  warning.

## [0.15.1] - 2026-11-23

### Added

- **Pre-registration amendment five** (`bench/PREREGISTRATION.md`), made before any real run:
  - One sweep is one harness, one model and one effort, and each sweep is its own registration
    under the same criterion.
  - The first registered sweep is `gemini-4-hydrogen-high` on agy.
  - It sets out what counts as evidence for each stop condition on agy.
- **Every agy cell's home listing** is kept in its logs as `home.txt`. The home itself is
  removed after the cell, and this listing is the evidence that `bare`'s held only the login.

## [0.15.0] - 2026-11-23

### Added

- **`reg bench --harness agy` runs the benchmark on Antigravity CLI**, so a model such as Gemini 4
  Hydrogen can be measured. Each cell runs in a `HOME` of its own holding only the copied login.
  None of your own `GEMINI.md`, skills, plugins or hooks reach it (ADR-0537).
- **The hook on agy.** agy's after-tool hook cannot add context, so a relay delivers the record
  instead. It injects the prompt's records before the first model turn, and each edited file's
  records one turn after the edit (ADR-0538).
- **The transcript on agy.** The metrics are read from the full transcript agy keeps, copied into
  the cell's logs.
- **Shell commands on agy** are allowed in every condition. Headless agy otherwise denies them.
- **agy model ids carry their effort** (`gemini-4-hydrogen-high`), and that is the row's effort.
  An `--effort` that contradicts the id is refused.
- `rules` is refused on agy, which has no path-scoped rules.

### Changed

- **The control strips a repository's own `.agents/` directory**, the rules, skills and
  `hooks.json` agy reads from a workspace, as it already strips `CLAUDE.md` and `AGENTS.md`.

## [0.14.0] - 2026-11-23

### Added

- **`reg bench --harness`** names the agent being driven. Each harness has its own adapter, which
  covers how the agent is launched and isolated, how a hook is wired into it, which conditions it
  can deliver, and how its transcript is read (ADR-0533). Claude Code is the first adapter and
  the default, and it runs exactly as before. Antigravity CLI, Codex and an OpenAI-compatible API
  are planned next.
- **`--effort`** passes a reasoning effort through as the harness's own flag. Each row now
  records `harness`, `effort` and the agent's `--version` beside the model.
- **`--agent-cmd`** names the agent command. `--claude` still works as an alias.

### Changed

- **One `--out` is one sweep.** `--append` refuses to add rows for a different harness, model or
  effort into an existing `runs.jsonl`, so two sweeps are never pooled into one criterion.
- **A condition a harness cannot deliver is refused** by name before any cell runs.
  `--conditions` now defaults to every condition the harness can deliver.
- **`GEMINI.md` is stripped in the control** alongside `CLAUDE.md` and `AGENTS.md`, because an
  agent reading it would otherwise be told about the tool.

## [0.13.1] - 2026-11-22

### Changed

- **The pull-request comment leads with the records about the changed lines.** When more than
  three records govern a file as a whole, rather than a function the diff touched, `reg report`
  folds them into one collapsed block. Each one is still detailed inside it, and none is dropped.
  Records about a touched function, and open records, stay in view. On a live check, a one-line
  edit to `reg.py` had listed 33 records. It now shows the one about the edited function, with
  the other 32 folded beneath it (ADR-0532).

## [0.13.0] - 2026-11-22

### Added

- **`reg bench` tests whether the reason matters, not just whether a record arrives.** The new
  `hook-rule` condition is `hook` with the injected record cut to its rule: the task title up to
  its first `;`, with no reason, reopen condition or body. Delivery is otherwise identical.
  `criterion.md` gains a secondary **reason band** (REASON HELPS, REASON HURTS or NO DIFFERENCE
  DETECTED) that compares `hook` with `hook-rule` over the invented tasks and never changes the
  registered band. It is in the default `--conditions`, so a sweep is now 600 cells per
  repository instead of 500. `bench/PREREGISTRATION.md` states it as a fourth amendment, with its
  expectation, made before any real run.

## [0.12.0] - 2026-11-22

### Added

- **The skills install in Hermes Agent.** `hermes skills tap add telharrar/chesterton` lists
  `decision-registry` and `reg-curate-docs`, and `hermes skills install
  telharrar/chesterton/<skill>` installs one. Both follow the Agent Skills spec. They now carry
  `license`, `author`, a `compatibility` line saying `reg` must be on PATH, and Hermes's tags,
  category and `requires_toolsets: [terminal]`.

### Fixed

- **Hermes refused to install `reg-curate-docs`.** Its scanner rated the skill `dangerous`,
  which `--force` cannot override. A single bullet warning against an edit to `AGENTS.md` began
  with an editing verb, and that is the pattern the scanner flags. The bullet is reworded. A new
  suite runs the scanner from a local Hermes against both skills; where no Hermes is installed,
  it checks only the spec.

## [0.11.0] - 2026-11-22

### Added

- **A GitHub Action that puts the reasons beside the diff.** Add `uses:
  telharrar/chesterton@v0.11.0` to a pull-request workflow, with `pull-requests: write`. It posts
  one comment listing the records that govern the code the pull request changes, narrowed to the
  changed lines, plus every fallback the change adds with no record, each with its `reg new`
  drafted. It edits that comment on every push and never touches a comment a person wrote. Then
  it runs `reg lint` as the gate. A fork's read-only token cannot post, so that case is a
  warning rather than a failed check. The report also goes to the job summary.
- **`reg report --diff REF`** prints that report as Markdown, so the same report can be read
  locally or posted elsewhere. Deleted files keep their records, since those are the ones to
  retire. Past `--budget` a record is named rather than detailed, and `--link-base` links each
  record to its file.

## [0.10.0] - 2026-11-22

### Added

- **`reg mcp` serves the registry to any MCP client.** Agents that run no hooks, such as Cursor,
  Claude Desktop, Gemini CLI and opencode, can now ask for records themselves. Four read-only
  tools run over stdio:
  - `records_for_file` takes a path, plus optionally the lines about to change. With lines, it
    narrows by function the way the hook does and lists the rest under `elsewhere`.
  - `show_record`
  - `search_records`
  - `suggest_records`

  Each gives exactly what the matching `reg ... --json` command prints. It is built on the
  official MCP SDK, which comes with a new extra: `uv tool install 'chesterton[mcp] @
  git+https://github.com/telharrar/chesterton@v0.10.0'`. Without the extra, `reg mcp` says how
  to install it, and nothing else in reg needs it.

### Changed

- **reg now needs Python 3.10 or newer** (it was 3.8). Python 3.8 and 3.9 are past end of life,
  and the MCP SDK needs 3.10. The CI floor job now runs every suite on 3.10. Core reg still
  needs only the standard library.

## [0.9.0] - 2026-11-22

### Added

- **`reg suggest` drafts the record a fallback is missing.** For every fallback-shaped site `reg
  scan` finds with no `@reg` marker, it prints a `reg new` command, one per enclosing function.
  The kind, file, `--symbol` and any pattern the rule cites are filled in, and the title, reason
  and falsifier are left as placeholders, because only the author knows them. It also gives the
  marker to add to each line. A function a fallback record already names is pointed at instead
  of drafted again. `--diff REF` limits it to added lines and `--json` gives the drafts as data.
  It writes nothing and always exits 0.
- **The hook asks for the record when an edit adds a fallback.** After an Edit or MultiEdit, a
  fallback-shaped line the edit wrote with no marker gets the same draft, placed after the
  records, while the agent that wrote it is still the reader. It is asked once per site per
  session, shrinks to one line over the budget, and never fires on a Write or on a file the scan
  leaves out. The skill now tells agents to answer it with a real reason or fix the code, never
  a placeholder.

### Fixed

- **On Python 3.8 to 3.11, the hook could crash on a deeply nested Python file and deliver
  nothing.** The parser that 0.8.0's narrowing uses has no stack guard before 3.12. A
  180,000-deep expression crashed the interpreter outright, which no error handler can catch,
  and CI failed at the 3.8 floor. Such a file (over 50,000 operator characters) is no longer
  parsed there. The hook delivers every record on it, and lint reports its symbol anchors as not
  verified instead of blocking.

## [0.8.1] - 2026-11-22

### Fixed

- **An interrupted `reg bench` cell could hang forever.** A Ctrl-C or SIGTERM that arrived
  inside Python's `Popen.wait`, just after it took its internal lock, left that lock held. The
  cleanup's own wait then blocked on it, with the agent already killed and never reaped. The
  runner now reaps the agent directly. The suite that interrupts a cell on purpose now forces this
  case deterministically.

## [0.8.0] - 2026-11-22

### Changed

- **A record that names a symbol reaches an edit only when the edit touches that symbol.** In
  a Python or shell file, the hook matches the lines an Edit changed against each named
  function's definition: Python from the first decorator to the last line, `Class.method`
  included; shell up to the next definition. Records about other functions in the file are
  named on one line (`about other symbols in this file ...`) instead of detailed, and records
  naming no symbol there arrive as before (ADR-0524). Anything the hook cannot place still
  delivers the whole file: Write, NotebookEdit, Codex's `apply_patch`, an empty or ambiguous
  edit, a file that does not parse, another language, a symbol the file no longer defines.
  Prompts and `reg query --file` are unchanged.
- **Check your `symbols:` entries.** A symbol used only as a lint tripwire on a record that
  governs the whole file now hides that record from edits elsewhere in it. Drop the symbol
  (`reg set ID --drop-symbol 'a.py::f'`), or name every function the record covers. Chesterton's
  own registry was reviewed: ADR-0149 dropped its symbol, and ADR-0117, ADR-0473, ADR-0516 and
  ADR-0522 gained the functions they also govern.

## [0.7.0] - 2026-11-22

### Added

- **Chesterton installs as a Claude Code plugin.** The repository is now a marketplace holding
  one plugin, `chesterton`: `/plugin marketplace add telharrar/chesterton`, then
  `/plugin install chesterton@chesterton`. The plugin brings the retrieval hook, on the same two
  events `reg setup claude` wires, and both skills (as `chesterton:decision-registry` and
  `chesterton:reg-curate-docs`). Its hook runs the `reg.py` in the plugin's own copy, so it needs
  only `python3` (ADR-0523). The plugin's version is the release, so `/plugin` offers each new
  release as an update. The hover-card mod still comes from `reg setup claude --mod`.
- **`reg doctor` sees the plugin.** `claude-hook` reports ok when the plugin is enabled in the
  user's or the project's settings, and warns when the plugin and a `reg setup claude` hook are
  both on, since every record would then arrive twice.

## [0.6.3] - 2026-11-22

### Changed

- **Every record body in Chesterton's own registry now fits the 250-word budget.** The 52 that
  were over it lose their provenance notes, narrative history and dated amendments. Each still
  keeps its conclusion, the alternatives it rejected, the cost it accepts and the measurement
  behind it. `.reg/budget-baseline` has no entries left. ADR-0518 gets a full body.

## [0.6.2] - 2026-11-22

### Changed

- **Chesterton's own registry drops from 108 to 93 records.** Nine records merge into four:
  - ADR-0268 and TODO-0273 fold into ADR-0272, record identity.
  - ASMP-0461, 0462, 0463 and 0468 become ASMP-0521, the shell-line heuristics. Their measured
    cases move into the comments above the regexes they explain.
  - ADR-0480, 0510 and 0515 become ADR-0522, what `reg set` may change.
  - ADR-0466 folds into ADR-0457.

  Fifteen more are retired after their reasoning moved into the code comment, test, skill or
  `AGENTS.md` line where an editor meets it. Every number stays in `.reg/tombstones`.

## [0.6.1] - 2026-11-22

### Changed

- **Chesterton's own registry drops 47 records** with `reg retire`: 35 closed TODOs, 6 eliminated
  fallbacks and 6 superseded decisions whose reasoning now lives in a test, a code comment or
  their successor record. 116 remain; `.reg/tombstones` keeps the 47 numbers.

### Fixed

- `reg retire` prints its `reg render` hint only for a record that was rendered, that is, one
  still in force.

## [0.6.0] - 2026-11-22

### Added

- **`reg retire ID`** takes a settled record out of the registry. It deletes the file and writes
  one line to the new, committed `.reg/tombstones`, so the number is never reissued and prose that
  cites the id still resolves. It refuses while an `@reg` marker or another record's
  `superseded_by` still names the record, and warns when the record was still in force.
  `--replaced-by` names the live record that carries its reasoning now; `--dry-run` writes
  nothing. It refuses while any record cannot be read, removes the record's own
  `.reg/budget-baseline` and `.reg/lint-acks` lines, and finishes a retire that was interrupted
  between its two writes without writing a second tombstone. Allocation never reissues a
  tombstoned number, including from a branch that has not seen the retire, and neither
  `reg renumber` nor `reg import` moves a record onto one. SCHEMA.md suggests
  `.reg/tombstones merge=union` in `.gitattributes`.
- **`reg show` and `reg refs` answer for a retired id**, with the git command that recovers its
  text.
- **A body word budget.** `body_budget` (default 250 words, fenced code excluded) warns on long
  record bodies: `body-too-long-new`, or `body-too-long` once grandfathered as `<id> body` in
  `.reg/budget-baseline`. It is never blocking. After upgrading, a registry with long bodies
  sees one warning per body; `reg lint --write-baseline --accept-new` grandfathers them (it also
  accepts any field over `field_budget` that is not yet in the baseline, so read what it prints).
- Lint rules `tombstone-unreadable`, `tombstone-collision`, `tombstone-duplicate` and
  `supersede-removed`. `reg new` refuses to allocate while `.reg/tombstones` has an unreadable
  line.

### Changed

- **The doctrine asks first whether a record earns its place**: would an editor make a harmful
  change without it, and does no comment or test already carry the reason? A fixed bug goes in its
  test and the CHANGELOG; `eliminated` is for a removed fallback someone is likely to put back; a
  decision needs an alternative someone could credibly pick; a stale paragraph is replaced, not
  corrected by an appended section. A new "Retiring a record" section says when to retire.
- `reg lint --write-baseline` runs when either budget is on, and keeps the entries of one that
  is off; it refuses only when both are 0. `reg renumber --collisions` carries `<id> body`
  entries too, and `reg doctor` reads them as the body budget's.

## [0.5.9] - 2026-11-22

The git history is collapsed into this one commit. The versions below lost their tags. Their
sections stay as the record of what changed.

### Added

- `CONTRIBUTING.md`, `SECURITY.md` and GitHub issue templates.

## [0.5.8] - 2026-11-10

### Fixed

- **An interrupted `reg bench` stops its agent.** The agent runs in its own session, so Ctrl-C
  never reached it: the cell's worktree was removed while the paid agent ran on in it, and SIGTERM
  left both behind. Any interruption, SIGTERM included, now stops the agent first.
- **The hook says when reg could not run.** A `REG_BIN` without its execute bit, or one whose
  interpreter is gone, made `reg-hook.sh` exit 126 or 127 instead of 0, and the session was never
  told the registry was skipped. It now exits 0 and says so, once per session, as it does when no
  reg is found.
- **`reg doctor` sees a hook that fails before reg runs.** It now reads the hook's `stderr.log` as
  well as `errors.log`, and its `claude-hook` check warns about a `REG_BIN` that cannot be executed
  and a `reg-hook.sh` that is no longer there.

## [0.5.7] - 2026-11-10

### Fixed

- **`reg query --file` answers for a path that spells a glob.** An existing `app/[id]/page.tsx`
  was read as a glob, matched nothing, and got "no records" while the hook delivered them.
- **`reg new` refuses a supersession cycle.** `--supersedes X --superseded-by X` wrote one, which
  lint then blocked for good; a record named twice in `--supersedes` is now one supersession.
- **`--root` no longer breaks `REG_BIN`.** `python3 reg.py --root DIR setup claude` and
  `pre-commit` resolved a relative `reg.py` after changing into DIR, so setup wrote a `REG_BIN`
  that does not exist.
- **Anchors lint will block are named when written.** `reg new` and `reg set --add-affects` now
  say when an anchor enters an excluded directory or a symbol does not resolve, as they already
  did for a glob matching nothing; `--add-symbol 'x '` no longer adds a duplicate of `x`.
- **Ordinary Markdown can sit in a record directory** without blocking `reg new` and lint
  (ADR-0518).
- **Record directories stay inside the repository**: a config naming one outside it is refused
  (ADR-0519).
- **Glob classes stay inside a path segment.** `[!x]` matched `/`, and `[[]` printed a
  `FutureWarning` on every command, the hook included.

## [0.5.6] - 2026-11-10

### Fixed

- **`reg renumber` keeps the registry linting clean.** It now moves `@reg` markers written with
  an unpadded number (`@reg 3`, `@reg ADR-3`), which it left dangling for lint to block; it no
  longer rewrites other records' `legacy_id`, which is provenance, not a citation; and it carries
  the record's `.reg/lint-acks` lines to the new id, as it already did the budget baseline.
- **`reg import` leaves code alone.** An unknown id inside a code span or block was wrapped in
  backticks of its own, which split the span and left the id bare, citing an unrelated record
  (TODO-0441).
- **`reg reanchor` follows a one-line `symbols:` or `affects:`.** One such record made the whole
  run fail, so no record was fixed.
- **Lint reads `~~~` blocks and double-backtick spans as code.** An id inside one raised the
  blocking `dangling-reference`.
- **`reg compact` does not end a sentence at an abbreviation.** "e.g. three attempts" was cut to
  "e.g." in the field the hook delivers.

## [0.5.5] - 2026-11-10

### Fixed

- **`reg scan --diff` scans every changed file.** A file whose name held a space or a non-ASCII
  character, or every file under `diff.mnemonicPrefix`, dropped out of the scan with no word, and
  the summary read as checked and clean (ADR-0147). This is the scan the pre-commit hook runs.
- **A new fallback after an added `++ ` line is reported as new.** Such a line showed in the diff
  as a file header, and the hunks after it were filed under the wrong name.
- **An unreadable `.reg/config` no longer crashes `reg scan`.** It scans without the config and
  says so.

## [0.5.4] - 2026-11-10

### Fixed

- **`reg render` never deletes text around the AGENTS.md block.** With reg's end line deleted by
  hand, a render appended a second block, and the next render replaced everything between the two
  start lines, the file's own text included. A block without exactly one start line and one end
  line after it is now refused, by `reg render`, `--check` and `reg doctor`, and a marker quoted
  in a sentence is no longer taken for one.
- **The render hook names a refusal as one.** A config error from `reg render --check` was reported
  as "rules files are out of date"; it is now reported as the failure it is.

## [0.5.3] - 2026-11-10

### Fixed

- **Concurrent edits to one record are no longer lost.** `reg set`, `reg supersede`,
  `reg reanchor`, `reg compact --apply` and `reg verify --migrate --apply` now take the lock
  `reg new` takes, so two at once wait for each other instead of each replacing the other's edit.
- **A rewrite keeps the body byte for byte.** A form feed, vertical tab, U+2028, U+2029 or NEL in
  a body was turned into a line break by any rewrite, even `reg set --owner`.
- **No header a YAML reader refuses.** A value holding a control character (a title pasted with
  terminal colour codes) is refused instead of written, and a bare `=` is quoted (ADR-0306).
- **An argument that is not UTF-8** is refused with a message instead of a traceback.

## [0.5.2] - 2026-11-09

### Fixed

- **`reg setup` knows its own hook by any path.** A hook entry whose `REG_BIN` and script name this
  reg and this hook through other links (an installer's own `bin/` and a symlinks directory on
  `PATH`) was reported as written by hand, and the run refused. It is now left as written, as an
  exact match is (ADR-0491).

## [0.5.1] - 2026-11-09

### Fixed

- **Hover cards in a subdirectory.** A session started below the repository root read record bodies
  from the wrong directory, so a record with no `reason` showed no summary. Bodies are now read from
  the root reg resolves, and a body that opens with a heading summarises as the paragraph under it.
- **Cards that stay current.** The cards reload after `reg.py` and `./reg.py` writes, `reg compact`,
  git commands that move the work tree, and an Edit or Write of a record file. A session never waits
  on reg to start, and a directory with no registry clears the previous one's cards. Record IDs past
  9999 and every prefix reg allows get chips.
- **`reg setup claude --mod` refuses an empty list.** An `env.CLAUDE_CODE_PLUGIN_DIRS` of `[]`,
  `false` or `0` is refused like any other value that is not a string, instead of overwritten.
- **The mod stays off once turned off.** It is set up while both its link and its settings entry are
  there: removing either turns it off, no later run brings it back, and a run drops an entry whose
  link is gone (ADR-0516). Wiring and listing in one run count as one change to `settings.json`.

## [0.5.0] - 2026-10-17

### Added

- **Hover cards for record IDs in Claude Code (`reg setup claude --mod`).** reg now ships a Claude
  Code mod, `integrations/claude/reg-hover`. `--mod` links it as `~/.claude/reg-hover` and appends
  that link to `env.CLAUDE_CODE_PLUGIN_DIRS` in `settings.json`, keeping every folder already
  listed. In a new session each record ID a reply names gets a chip under the reply, and hovering
  it shows the record's kind, disposition, title and reason; hover needs the fullscreen terminal or
  the desktop app. The mod is opt-in; once set up, a plain `reg setup claude` keeps its link
  current, so an upgrade carries it along (ADR-0516).

## [0.4.19] - 2026-10-10

### Changed

- **Every tag has a GitHub release.** Releases now exist for v0.3.0 through v0.4.18, each titled
  `Chesterton X.Y.Z` with its CHANGELOG section as notes, and publishing the release is now the last
  step of every change (ADR-0489). The whole release procedure is in `AGENTS.md`, which every agent
  session in this repository loads.

## [0.4.18] - 2026-10-06

### Added

- **`reg set` changes a record's symbols and drops its globs.** `--add-symbol PATH::NAME` (refused
  unless it resolves), `--drop-symbol PATH::NAME` and `--drop-affects GLOB` join `--add-affects`;
  each names one entry exactly and repeats, and drops apply before adds, so
  `--drop-symbol a.py::load --add-symbol a.py::read` carries a function renamed in place, the
  `bad-symbol` `reg reanchor` cannot repair. A record keeps at least one glob, a dropped anchor is
  named on stderr, and no flag writes an anchor list whole (ADR-0515). `reg lint` names the repair
  when it reports a `bad-symbol`.

## [0.4.17] - 2026-10-05

### Changed

- **The suites run in about half the time, with the same assertions.** Each `reg` call a suite
  made compiled all of `reg.py` from source, since Python never caches a script; the suites now
  run reg through `tests/_reg_cli.py`, which imports it from bytecode compiled once per suite
  (ADR-0511). Fixtures of many records are built in one process (ADR-0512), and four tests no
  longer sit out a full sleep or timeout. A pre-push run on a loaded 12-core machine went from
  169s to 94s.
- **`test_reg_records.sh` and `test_reg_tools.sh` are each split in three**, so the parallel run
  no longer waits on two ~100s suites (ADR-0513). The commit-time `reg-tests` hook runs the three
  records parts side by side: ~110s at commit is now ~22s.
- **`tests/run_suites.sh --match GLOB`** runs one family of suites, and a run that finds no suite
  now fails instead of passing (FLBK-0514).

## [0.4.16] - 2026-10-04

### Added

- **`reg set --replace-body OLD NEW` corrects a record's body.** OLD must occur exactly once in
  the body and NEW may be empty; the flag repeats, applied in order. The match never reaches the
  header, a correction that would leave the body blank is refused, and the write is validated and
  dated like every `reg set`. A body is corrected, never rewritten whole: a different conclusion
  is still a new record and `reg supersede`, and a title still never changes (ADR-0510).
- **`reg lint` warns `body-placeholder`** on a body that still opens with the `TODO: …` line
  `reg new` writes, above text of its own, and names the command that removes it.

### Fixed

- **reg's placeholder line no longer outlives the body written under it.** A record made without
  `--body` kept the `TODO: …` prompt above whatever `reg set --append-body` added, and only a
  hand edit could remove it. `reg set` now drops the line once the body has text of its own,
  including the wording older releases wrote; a body that is only the placeholder keeps it
  (TODO-0509).

## [0.4.15] - 2026-10-04

### Changed

- **Codex CLI 0.160.0 delivers records the way 0.159.2 did.** No code changed. Re-measured with
  one `codex exec` in a scratch repository: Codex edited a governed file through `apply_patch`,
  and the record reached it after the edit through `PostToolUse`. With both a global and a
  project hook entry installed, the record arrived once, not twice. The note is on ADR-0504.

## [0.4.14] - 2026-10-04

### Changed

- **This repository commits its rendered rules files.** `render_targets` is `agents` and `claude`:
  an index block in `AGENTS.md`, which Codex reads, and one path-scoped file per live record under
  `.claude/rules/reg/` for Claude Code. The gate's `reg render --check` now checks something here.
  Codex needs no target of its own: it has no path-scoped rules format, and the hook's stand-down
  for a current rules file covers only Claude Code's `Edit` and `MultiEdit`, never `apply_patch`
  (ADR-0508).

## [0.4.13] - 2026-10-04

### Fixed

- **A typo after an underscore passed `reg tool flags`.** A long flag was read only up to its
  first underscore or capital, on the capture and the invocation alike, so `--max_target_seq`
  read as `--max`, matched `--max_target_seqs` read the same way, and passed; `--Xmx` was never
  read at all. A long flag is now read whole, on both sides at once.
- **A flag's value could be read as a flag.** In `--foo=--bar`, `--bar` was checked as a flag of
  its own. It no longer is; the flag before the `=` still is.

## [0.4.12] - 2026-10-03

### Added

- **`.reg/tools.local` gives a tool its location on one machine.** The shared `.reg/tools` can name
  only places every machine can spell, so a tool installed under `/opt` or in a home directory had
  no location at all. An untracked `.reg/tools.local`, one `name<TAB>location` row per tool,
  replaces the declared location on that machine. A row holds any location the manifest accepts,
  or a directory written absolute or under `~/`. As with a declared location, a tool the row's place
  does not hold is `location-missing`, never looked up elsewhere. A bad row is `bad-location` for
  that tool, and an unreadable file is `location-unreadable` for every tool, never "no override". A
  capture through a row records `location_from` in its meta. `reg tool list` shows `here:`,
  `reg doctor` names the tools a row locates, and `reg lint` never reads the file.

## [0.4.11] - 2026-10-03

### Added

- **`reg doctor` checks reg's Codex hook.** A thirteenth check, `codex-hook`, reads Codex's
  `hooks.json` (`$CODEX_HOME`, default `~/.codex`, and the repository's own `.codex/`). It warns
  when an entry names a `reg` or a `reg-hook.sh` that is gone, and when Codex has not approved an
  entry in `/hooks` or has it switched off. Codex skips such a hook without a word, so until now
  this read as "no records govern this file". The approval is read from `$CODEX_HOME/config.toml`
  by the entry's position. Its hash is Codex's own, so an entry edited after it was approved reads
  as approved here and as modified in `/hooks`.

## [0.4.10] - 2026-10-03

### Added

- **`reg setup codex` puts reg's hook in Codex.** Codex runs hooks with the same events, payload
  fields and `additionalContext` as Claude Code, so the same `reg-hook.sh` serves it. The command
  links the script under `$CODEX_HOME` (`~/.codex`) and merges two entries into its `hooks.json`
  beside any already there: `PostToolUse` on `^apply_patch$` and `UserPromptSubmit`. Same rules as
  `reg setup claude`: nothing it did not make is replaced without `--force`, `--dry-run` prints the
  plan. Codex runs a hook only once you approve it in its `/hooks` screen, so the command says so
  when it writes the entries. Skills: `reg setup skills ~/.agents/skills`.

### Fixed

- **The hook read no file from a Codex edit.** Codex's `apply_patch` names its files only inside
  the patch, so `reg hook` found none and said nothing, which reads as "no records govern this
  file". It now reads the `*** Update File:`, `*** Add File:`, `*** Delete File:` and
  `*** Move to:` lines of an `apply_patch` payload.

## [0.4.9] - 2026-10-03

### Added

- **`reg pre-commit lint|render|scan` runs the published hooks with an installed reg.** A repository
  that installs reg can now gate commits with `repo: local`, `language: system` and
  `entry: reg pre-commit lint`, instead of also pinning a `rev:` of this repository. The wheel now
  ships the three hook scripts, and `reg pre-commit` runs one with `REG_BIN` set to itself, so the
  gate behaves exactly as the published hooks do: render regenerates stale rules files and fails so
  they get staged, lint also runs `render --check`, scan never blocks. The `repo:`/`rev:` form is
  unchanged. See the reference's pre-commit section for the whole block.

## [0.4.8] - 2026-10-03

### Added

- **`reg setup skills DIR...` links both skills into any agent's skills directory.** `reg setup
  claude` covered Claude Code only, so another agent's skills still had to be linked from a
  checkout. This links `decision-registry` and `reg-curate-docs` into each DIR you name (for
  example `~/.config/opencode/skills` or `~/.agents/skills`) by the same rules: links to the shipped
  copies, a link reg made is re-pointed, anything else is a conflict, one conflict in any DIR writes
  nothing, `--force` moves yours aside, and `--dry-run` prints the plan. A missing DIR is created;
  one that is a file is refused. reg does not hardcode where each agent looks; the caller names it.

## [0.4.7] - 2026-10-03

### Added

- **A declared tool can say where it lives.** Column 2 of `.reg/tools` is now the location:
  `conda:<env>` (that conda or mamba environment's `bin/`, found by reading
  `~/.conda/environments.txt` and the env directories, never by running conda) or `repo:<dir>` (a
  directory inside the repository). Set it with `reg tool add NAME --location ...`; read it with
  `reg tool list --field location`. A declared location is the only place looked: if it is absent
  or does not hold the tool, the cause is `location-missing`, never a `PATH` lookup, so a tool
  installed in several environments is no longer probed and captured from whichever one `PATH`
  lists first. An environment name two environments share is `ambiguous-location`, naming both.
  The values the column held before (`any`, `pin`, `unversioned`) mean `PATH` as they always did,
  so every existing manifest reads unchanged; the header now names the column `location`.
- **A tool with no version flag can be versioned.** `--version-cmd conda-pkg:<package>` reads the
  package's record from the environment holding the tool, matched on the package name;
  `--version-cmd git-rev:<dir>` reads `git describe --always --dirty` of a checkout in the
  repository, keeping `-dirty`. Two new causes apply to these sources only:
  `ambiguous-version` (two records of the package disagree) and `version-command-failed` (the
  source cannot be read on this machine). `sh:` and any other unknown source are refused at
  `tool add` and never run at probe.
- **The capture meta says where the help came from:** `location` and `version_source`, both
  printed by `reg tool show`.

### Changed

- **`reg doctor` separates the ways a declared tool can fail to resolve:** absent from `PATH`,
  declared location missing (both info), and ambiguous or unreadable (warn).
- **Captures whose versions are not numeric are ordered by capture date.** A git revision has no
  order of its own, so `newest_capture` now orders those by the meta's `captured:` date instead of
  lexically; a directory with no meta still counts as the newest, so a half-written capture is
  never skipped over.

## [0.4.6] - 2026-10-02

### Added

- **`reg doctor` names facts kept beside the registry.** The new `legacy-docs` check warns about
  ADR files in the form ADR tools write (`docs/adr/0001-slug.md`, as adr-tools does) in
  any `adr`, `adrs` or `decisions` directory, and names `reg import <dir> --remove-source` as the
  fix. This includes ADR directories outside `adr_dir`, which `reg lint` cannot see. Pre-registry
  documents at the root or in `docs/` (`BACKLOG.md`, `TODO.md`, `DECISIONS.md`, `NOTES.md` and
  the like) are reported as info, pointing to the `reg-curate-docs` skill: a backlog of work with
  no code to anchor to yet is allowed, so these never change the exit code. Nothing is merged
  automatically.

### Fixed

- **A doctor test could fail on a line that was there.** `tests/test_reg_doctor.sh` piped the
  report into `grep -q`, which can kill the writer with SIGPIPE under `pipefail` (exit 141). It
  reads a here-string now.

## [0.4.5] - 2026-10-02

### Changed

- **The `AGENTS.md` index block says where a new fact goes.** Besides the anchor list, the block
  `reg render --target agents` writes now tells the agent to record a new decision, assumption,
  fallback or piece of deferred work with `reg new`, and not in `BACKLOG.md`, `TODO.md`,
  `DECISIONS.md` or a notes file. An agent that reads only `AGENTS.md` (Codex, opencode) never
  loads the `decision-registry` skill, so this line is the only place it learns that. Repositories
  rendering the `agents` target see the block change on their next `reg render`.

## [0.4.4] - 2026-10-02

### Added

- **`reg doctor` checks the links `reg setup claude` made.** The new `claude-links` check warns
  when `~/.claude/reg-hook.sh` or one of the two skill links points at something that is gone,
  for example after uninstalling reg or moving a clone. A dangling hook script makes every hook
  run fail, and `claude-hook` (which reads only `REG_BIN`) could not see it. `reg setup claude`
  re-points them. A real file in one of those places is not judged.

## [0.4.3] - 2026-10-02

### Changed

- **The test runner runs suites in parallel.** `tests/run_suites.sh`, which the pre-push hook
  calls, ran every suite in turn, so a push waited for all of them added together. It now takes
  `--jobs N` (default: half the cores, 2 to 8; `REG_SUITE_JOBS` sets it). A failed suite is named,
  with the end of its output. On a loaded 12-core machine the full run dropped to about two
  minutes.

## [0.4.2] - 2026-10-02

### Added

- **`reg setup claude` installs the Claude Code hook and both skills.** It links
  `~/.claude/reg-hook.sh` and `~/.claude/skills/{decision-registry,reg-curate-docs}` to the files
  this `reg` ships, and adds the two hook entries to `settings.json` with `REG_BIN` naming the
  `reg` that ran it. It works from a clone or a `uv tool`/pipx install; the wheel now carries
  `integrations/` and `skills/`.
  - A re-run changes nothing.
  - A file it did not link, or a hook command written by hand, is a conflict. With any conflict
    it writes nothing; `--force` moves the file aside.
  - A `settings.json` that does not parse is always refused.
  - `--dry-run` prints the plan.

## [0.4.1] - 2026-10-02

### Fixed

- **The Claude Code hook works with a `uv tool` or pipx install.** `reg-hook.sh` passed whatever
  `reg` it found to `python3`, so the console script those installs put on PATH, or name in
  `REG_BIN`, failed as a SyntaxError and every edit read as "no records apply". A `.py` still runs
  through `python3`; anything else is executed, as the pre-commit hooks already did.

## [0.4.0] - 2026-10-02

### Added

- **`reg` installs with `uv tool install` or `pipx install`.** A `pyproject.toml` builds a
  dependency-free wheel, distribution `chesterton`, whose `reg` command is the CLI. The wheel
  carries `patterns/`, `langsets/`, `toolsets/` and `bench/` inside the package. A checkout still
  runs `reg.py` as before and reads them from beside it.
- **`peek_hit` on every `reg bench` row.** It is true when a `git show`, `git log`, `git diff` or
  `git cat-file` call's output contained the injected record's id. That makes the
  pre-registration's exclusion rule for `peeked` a query over `runs.jsonl`.

### Changed

- **Every change is now its own release.** Each one bumps the patch level and gets a tag, so
  there is always a tag to pin. A new suite checks that the README's tags and this file match
  `__version__`.

### Fixed

- **`reg bench` no longer shows the model which cell it is in.** A cell ran in
  `<out>/worktrees/<label>-<condition>-<task>-r<rep>`, and Claude Code shows the model its working
  directory, so every condition saw the task's name and its own arm. Cells now run in a fresh temp
  directory named after the repository.
- **`reg bench`'s setup commit no longer leads to the record.** One commit, titled
  `docs: record and module`, carried both the record and the package, so `git log` on the package
  and then `git show` printed the record. Setup is now three commits (record, package, condition)
  with generic messages.

## [0.3.0] - 2026-09-28

First release.

### Added

- **Records.** Five kinds (`decision`, `assumption`, `fallback`, `constant`, `deferred`), one
  fact per Markdown file with a strict YAML-subset header, a required `disposition`, `affects`
  anchors and a `reopen_when` falsifier. Ids come from one repository-wide counter;
  `reg new` allocates them after fetching every ref, and `reg renumber --collisions` repairs a
  collision between clones.
- **Authoring and querying.** `reg new`, `set`, `supersede`, `show`, `refs`, and `query`
  with combinable filters (`--file`, `--open`, `--kind`, `--grep`, `--since`, `--stale`,
  `--summary`, `--json`). `reg completion` for bash and zsh.
- **Delivery to agents.** A Claude Code hook (`integrations/claude/reg-hook.sh`) for
  `PostToolUse` and `UserPromptSubmit`, budgeted and deduplicated per session. `reg render`
  compiles live records into Claude, Cursor, Copilot and `AGENTS.md` rules files, with custom
  targets through `render_define`. Two agent skills: `decision-registry` and `reg-curate-docs`.
- **Gates.** `reg lint` (structural and blocking, with `--json`, `--self-test`, a prose budget
  ratchet and `.reg/lint-acks`), three published pre-commit hooks (`reg-render`, `reg-lint`,
  `reg-scan`), and `reg init --pre-commit`, which pins them to the running release.
- **Falsifiers.** `reg verify` runs a record's optional `check` command, opt-in per repository,
  with four outcomes (`HOLDS`, `REOPEN`, `UNEVALUABLE`, `NO-CHECK`) on distinct exit codes,
  parallel runs and a per-clone history of the last outcome.
- **Discovery.** `reg scan`, an advisory scan for fallback-shaped code in Python, shell,
  JavaScript, Go and Rust, extensible through `.reg/config` and `.reg/langsets/`, with
  `--diff REF` for added lines only.
- **Maintenance.** `reg import` for MADR, Nygard and minimal ADR directories, `reg reanchor`
  after a rename, `reg compact` for over-budget prose, and `reg doctor` for configuration drift
  and a silently failing hook.
- **External tools (optional).** `reg tool` declares the CLIs a repository invokes, captures
  their `--help` verbatim and checks the long flags an invocation uses against the capture.
- **Benchmark.** `reg bench` measures whether a delivered record changes an agent's edit, in
  the user's own repository, under five pre-registered conditions.

[Unreleased]: https://github.com/telharrar/chesterton/compare/v0.30.1...HEAD
[0.30.1]: https://github.com/telharrar/chesterton/compare/v0.30.0...v0.30.1
[0.30.0]: https://github.com/telharrar/chesterton/compare/v0.29.0...v0.30.0
[0.29.0]: https://github.com/telharrar/chesterton/compare/v0.28.0...v0.29.0
[0.28.0]: https://github.com/telharrar/chesterton/compare/v0.27.16...v0.28.0
[0.27.16]: https://github.com/telharrar/chesterton/compare/v0.27.15...v0.27.16
[0.27.15]: https://github.com/telharrar/chesterton/compare/v0.27.14...v0.27.15
[0.27.14]: https://github.com/telharrar/chesterton/compare/v0.27.13...v0.27.14
[0.27.13]: https://github.com/telharrar/chesterton/compare/v0.27.12...v0.27.13
[0.27.12]: https://github.com/telharrar/chesterton/compare/v0.27.11...v0.27.12
[0.27.11]: https://github.com/telharrar/chesterton/compare/v0.27.10...v0.27.11
[0.27.10]: https://github.com/telharrar/chesterton/compare/v0.27.9...v0.27.10
[0.27.9]: https://github.com/telharrar/chesterton/compare/v0.27.8...v0.27.9
[0.27.8]: https://github.com/telharrar/chesterton/compare/v0.27.7...v0.27.8
[0.27.7]: https://github.com/telharrar/chesterton/compare/v0.27.6...v0.27.7
[0.27.6]: https://github.com/telharrar/chesterton/compare/v0.27.5...v0.27.6
[0.27.5]: https://github.com/telharrar/chesterton/compare/v0.27.4...v0.27.5
[0.27.4]: https://github.com/telharrar/chesterton/compare/v0.27.3...v0.27.4
[0.27.3]: https://github.com/telharrar/chesterton/compare/v0.27.2...v0.27.3
[0.27.2]: https://github.com/telharrar/chesterton/compare/v0.27.1...v0.27.2
[0.27.1]: https://github.com/telharrar/chesterton/compare/v0.27.0...v0.27.1
[0.27.0]: https://github.com/telharrar/chesterton/compare/v0.26.2...v0.27.0
[0.26.2]: https://github.com/telharrar/chesterton/compare/v0.26.1...v0.26.2
[0.26.1]: https://github.com/telharrar/chesterton/compare/v0.26.0...v0.26.1
[0.26.0]: https://github.com/telharrar/chesterton/compare/v0.25.2...v0.26.0
[0.25.2]: https://github.com/telharrar/chesterton/releases/tag/v0.25.2
