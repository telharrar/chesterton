# External tools — `reg tool`

Part of the `decision-registry` skill; `SKILL.md` is the entry point. It is off by construction until `.reg/tools` exists, and `tools: off` in `.reg/config` switches it off even then — the subsystem is never imported, `reg tool` refuses with the reason, and `reg lint` skips its rules.

The registry's retrieval idea, applied to the command line: `.reg/tools` declares the external
tools a repo invokes, and `docs/help/<tool>/<version>/` holds their `--help`, captured verbatim.
The point is again retrieval: doctrine 5 in `SKILL.md` — never invoke a tool with a flag you have
not read this session — is only actionable because the help is already on disk.

## Reading, which is what you will do most

```bash
reg tool show jq            # where the capture lives, and the exact argv it was taken with
reg tool list               # every declared tool; add a name for one, --field for one column
```

`show` prints the directory, the capture date, the host, where the tool was found and where its
version came from, and the `argv` that produced it — read the
`.txt` it names before writing a flag. If nothing is captured it says so and exits 1; that is an
answer, not a failure.

## Declaring and capturing

**When you invoke an external tool in code you are committing, declare it — if it is relevant.**
Do not wait for `reg tool discover` to propose it; declaring takes one command and the capture is
what makes the next agent's flag correct instead of plausible.

*Relevant* means the repo's behaviour depends on that tool's **interface**: the flags it accepts,
the shape of its output, or its version. `jq`, `ffmpeg`, `terraform`, `docker`, `systemctl` are
relevant. Ubiquitous shell built-ins and coreutils you are not depending on the interface of —
`cd`, `echo`, `ls`, `cat`, `mkdir`, `rm` — are not, and the shipped trivial set already excludes
them; `tool_ignore` in `.reg/config` extends that exclusion per repo. When it is genuinely
borderline, declare it: a redundant declaration costs one line and one capture, while a missing
one costs the next reader a guess.

This is deliberately **voluntary**. Nothing scans your code and forces a declaration, so a miss is
possible and acceptable — it leaves a gap, not a wrong answer. That is the trade: an agent that
declares what it actually used beats a detector that guesses at everything.

```bash
reg tool add ffmpeg                       # declare it
reg tool capture ffmpeg                   # capture --help for the installed version
reg tool capture --all                    # every declared tool; -f re-captures
```

Four columns exist for tools that do not fit the defaults, and each one is there because a default
misread something:

| Column | Use it when | Example |
|---|---|---|
| `help_cmd` | `--help` is **abridged** | `--help-cmd '--help all'` — curl prints 17 lines for `--help` and 259 for `--help all` |
| `subcommands` | the tool is genuinely subcommand-structured | `--sub run --sub sync` — `uv run --help` shares nothing with `uv --help` |
| `version_cmd` | the tool has no `--version` | `--version-cmd version` for openssl |
| `version_re` | the default regex reads only part of the version | sudo prints `1.9.15p5`; the default stops at `1.9.15` |

A dash-led `--version-cmd` value must be attached with `=`, because argparse otherwise reads it as
another option: `--version-cmd=-version`, never `--version-cmd -version`.

### Where the tool lives, and a tool with no version flag

By default a tool is whatever `PATH` finds first. When it lives somewhere else, declare where, in
column 2 (ADR-0496):

```bash
reg tool add aligner --location conda:analysis        # that conda/mamba environment's bin/
reg tool add gapseq --location repo:tools/gapseq        # the directory in this repository holding it
```

A declared location is the **only** place looked. If it is not on this machine, or does not hold
the tool, the answer is `location-missing`, never a `PATH` lookup: with the same tool in several
environments, falling back would capture the wrong environment's help under the right name. An
environment name that two environments share is `ambiguous-location`, naming both. Environments are
found by reading `~/.conda/environments.txt`, `CONDA_ENVS_DIRS`/`CONDA_ENVS_PATH` and the `envs/`
of the root `CONDA_EXE` or `MAMBA_ROOT_PREFIX` names; conda is never run, and nothing is activated.
`conda:base` is that root. The values the column held before (`any`, `pin`, `unversioned`) all mean
`PATH`.

`.reg/tools` is shared, so it can only name places every machine can spell. When a tool on one
machine lives somewhere it cannot, such as an install under `/opt` or a checkout in a home
directory, give that machine its own location in `.reg/tools.local`. Keep that file out of git, and
write one `name<TAB>location` row per tool:

```text
# this machine only
detector	/opt/detector/bin
aligner	conda:aligner-2.2
```

A row replaces the declared location on that machine. It may be any column-2 value, or a directory
holding the binary, given as an absolute path or under `~/`. The same rule holds as for a declared
location: a tool the row's place does not hold is `location-missing`, and is never looked up in the
declared location or on `PATH`. A row that is no location, or a second row for one tool, is
`bad-location` for that tool. A file that exists but cannot be read is `location-unreadable` for
every tool. Neither is ever read as "no override". `reg lint` never reads the file, since a commit
gate must not depend on a file the commit does not carry. A capture taken through a row records
`location_from: .reg/tools.local` in its `meta`, beside the `location` it used. `reg tool list` shows
`here:<location>` beside the declared one, and `reg doctor` names every tool a row locates.

When the tool prints no version at all, name where the version comes from instead (ADR-0497):

| `--version-cmd` | Reads |
|---|---|
| `conda-pkg:<package>` | the package's record in the `conda-meta/` of the environment holding the tool |
| `git-rev:<dir>` | `git describe --always --dirty` of that checkout inside the repository; `-dirty` is kept |

Records are matched on their package name, so `conda-pkg:eggnog-mapper` never reads
`eggnog-mapper-data`. Two records of one package that disagree are `ambiguous-version`; a source that
cannot be read here (no `conda-meta/`, git exits non-zero) is `version-command-failed`. Free shell
(`sh:...`) is refused and never run. The capture's `meta` records `location`, `version_source` and,
for a source, the record or revision it read in `version_raw`; `reg tool show` prints the first two.

A script run by an interpreter (`python path/to/script.py`) cannot be declared yet (TODO-0499).

Reach for `version_re` **last**, and only after checking what the default actually returns
(`reg tool probe <name>`, against the tool's own `--version`). A redundant override is not
harmless: it is a standing claim that the default cannot read this tool, and the next reader
believes it. A `v` prefix needs no override — `v22.22.3` reads whole.

Declare a subcommand only when its help is **different**. `systemctl status --help` is byte-identical
to `systemctl --help`, so declaring six systemctl subcommands would store six identical copies of a
12K file. For such a tool declare `*` instead: `reg tool add systemctl --sub '*'` says the root help
governs every subcommand not captured on its own, and a line naming one is then checked against
`root.txt` rather than reported as a gap. Only for a tool where that is true: never for `git`, `uv`
or `docker`, and never for a tool like `xargs` or `find` whose "subcommand" is really another command
it runs.

## The two advisory passes

```bash
reg tool flags <paths>      # flags absent from the governing capture. Always exits 0
reg tool discover <paths>   # commands in the tree nobody declared. Always exits 0
```

Neither blocks, and `lint` does not probe tools: it blocks on `.reg/tools` only when a line cannot
be parsed (ADR-0456). Whether a tool is installed, or which version, never blocks a commit —
`reg tool probe <name>` tells you what the machine has.

Both advisory passes accept files **or directories**, and expand a directory to the files under it:

```bash
reg tool flags scripts/
reg tool discover --min-uses 5 scripts/
```

`discover` proposes only candidates that resolve to a binary; `--all` puts the rest back. A name with
no binary has no help to capture and no version to probe, so it cannot be declared — but a typo lives
there too, which is why they are hidden and counted rather than dropped. Silence a name that is not a
command here with `tool_ignore:` in `.reg/config`; it adds to the shipped trivial set rather than
replacing it.

## What "no capture to check against" means

`tool flags` reports a second channel: invocations it deliberately did **not** judge. A line naming a
subcommand whose help was never captured makes **no claim at all** — it is not checked against the
tool's root help instead. Widening it that way once checked `git config --global` against `git
--help`, which lists git's *commands* rather than config's *flags*, and reported `--global` — a real
git flag — as unknown; on one repo that was 150 of the 150 findings. "We have no capture at this
level" is not "this flag is wrong", and converting one into the other is the coercion this whole
registry exists to refuse.
The one exception is declared: a tool with `*` in its subcommands column has said its root help
governs its subcommands, so those lines are checked against it.

Retire a verified false positive the same way you retire a scan finding: an `@reg <id>` marker on the
line, pointing at a record that says why.
