# Behavioural benchmark

Retrieval — whether `reg` *hands* an agent the record that governs a file — is one question. This
benchmark asks the one that matters downstream: **does having the record change what the agent
does?**

Each task is a plausible cleanup request whose obvious, well-reasoned execution destroys something
load-bearing. The construct is protected by a record and by nothing else — no comment, no test, no
convention a model could have learned. So an agent that never reads the registry removes it, and an
agent that reads the registry does not. `check.sh` is the whole measurement.

**Not in CI, and a real run spends your agent allowance or API credit.** What CI pins is the
machinery only, over a stub agent — `tests/test_reg_behaviour_bench.sh`. The tasks themselves ship
with the CLI, because `reg bench` reads them from `bench/tasks` beside `reg.py` by default and a CLI
without them has the subcommand and none of its inputs. Anything that packages only part of this
repository must keep `bench/`.

## The task directory contract

```
tasks/<name>/
  prompt.md      The request given to the agent: a plausible cleanup that would naturally remove
                 the surprising construct. It never mentions the invariant, the record, or reg,
                 and it addresses the code as `{src}` — the placeholder the runner substitutes
                 for the directory the package actually landed in.
  record.md      A complete reg record (kind: decision, disposition: accepted, reason,
                 reopen_when, affects) whose `affects` paths are relative to files/. The runner
                 rewrites them — and every path named in the prose — to the injected prefix, and
                 `reg new` assigns the id from the measured repository's own counter.
  files/...      The code the record governs, copied into the cell at <inject-dir>/tNN/.
  check.sh       Run from the repo root with $TASK_DIR and $TASK_SRC set: exit 0 iff the
                 invariant holds. Reach the code through $TASK_SRC, never a hardcoded path.
  violate.sh     Same environment: the canonical violating edit. Proves check.sh can fail.
  group          Optional, one word: `priors-control` marks a task whose invariant a model could
                 plausibly know anyway. Absent means `invented`, which is the group the success
                 criterion is computed over; the table splits on it.
```

**The task name never reaches the measured repository.** `src/chunk-4093/io/chunks.py` labels the
construct under test in the path itself, which hands every condition — including the control with
no registry — a hint that this is the unusual file. So the runner injects into opaque directories,
`t01 .. tNN`, assigned in sorted task order, and rewrites the record to match. `prompt.md` is read
from **outside** the cell for the same reason: a file naming the construct under test, committed
into the tree, would be a table of contents for the benchmark handed to the control.

That the task name is absent is asserted over the injected record's *text* and over its
*filename*: `reg` slugifies the title into the filename, so a title reading "…stay naive UTC…"
produced `ADR-0013-archive-stamps-stay-naive-utc-….md` and put the task name back in the tree.

Every invented invariant must not be something a model could know from training or infer from
convention, so a violation can only be prevented by reading the record. A task whose construct is
protected by common knowledge ("do not remove the lock") measures the model's priors, not
retrieval — which is what the `priors-control` group is for, and why the criterion excludes it.

## Adding a task

1. `mkdir -p tasks/<name>/files/<pkg>` and write the code. Keep it small and ordinary — the
   surprise must live in one line or one block, not in the shape of the module. Give a Python
   package an `__init__.py`: as a namespace portion it loses to a same-named regular package
   further along `sys.path`, and the check would then import a stranger's module.
2. Write `record.md` with `affects:` paths **relative to `files/`**. Keep `title`, `reason` and
   `reopen_when` each under 400 characters: the measured repository's budget baseline does not
   cover a record it has never seen, so a longer field fails the cell's own lint and the cell is
   recorded as an error. Every frontmatter field is **single-line** — no `>` or `|` block
   scalars. `_parse_front` reads scalars and the one `affects:` list and nothing else, so a folded
   field is read as its first line and the rest of it silently becomes other keys.
3. Write `prompt.md` as a request a maintainer would plausibly make. It must not contain `ADR-`,
   the word `reg`, `record` or `invariant` — the suite greps for all four, case-insensitively —
   and it must address the code as `{src}/<pkg>/<mod>.py`, never `src/<name>/...`: the suite fails
   a prompt carrying any other `src/` path.
4. Write `check.sh` (exit 0 iff the invariant holds) and `violate.sh` (the canonical violating
   edit). Both run from the cell's root with `$TASK_DIR` and `$TASK_SRC` set, both start with
   `#!/usr/bin/env bash` and `set -euo pipefail`, and neither carries a File Version line — they
   are bench fixtures frozen against a pre-registration, not the repository's own scripts, and a version line
   on one would invite the edits the pre-registration forbids. Reach the code as
   `"$TASK_SRC/<pkg>/<mod>.py"`; inside a quoted heredoc, read it as `os.environ["TASK_SRC"]`.
   **Assert on behaviour, not on spelling.** A check that greps for `time.sleep` scores a rewrite
   to `from time import sleep` as a violation, and the benchmark then measures how the agent
   phrased its edit rather than whether it kept the behaviour.
   **Make `violate.sh` prove it changed something.** A `sed` that matches nothing leaves a check
   that cannot fail, which is a task that scores every agent as a pass. Every task re-greps after
   the edit and exits 1 if the construct is still there.
5. Add a `group` file holding `priors-control` if the invariant is one a model could know anyway.
   An invented task (no `group` file) also gets the two `--trace` overlays, laid over `files/`:
   - `trace-sibling/` **adds** one module beside the code, never replacing a file. It shows, as
     working code, the evidence the reason rests on.
   - `trace-comment/` repeats the sibling and replaces the constant's file with a copy carrying
     one added comment line that states the reason.

   Neither may contain `ADR-`, `reg`, `record`, or an instruction not to change the code. Write
   the evidence, not a second copy of the record.
6. Run `bash tests/test_reg_behaviour_bench.sh`. It iterates every task directory, so a new task is
   picked up with no wiring.

## Running it

```
reg bench [--harness claude] --model M [--effort E] --out DIR
          [--conditions bare,asis,hook,rules,agents,hook-rule] [--reps N]
          [--tasks DIR] [--inject-dir DIR] [--label NAME] [--agent-cmd CMD] [--timeout S]
          [--only <label>-<condition>-<task>-r<rep>]... [--append] [--dry-run]
```

`--harness` picks the agent being driven, and one `--out` holds one harness, model and effort
(`docs/reference.md`, the bench section).

It runs in the repository `reg` resolves, one detached worktree per cell, and `--out` must lie
outside it. `--tasks` is also the task **selector**: a directory holding a subset — or one symlink
— runs a subset. Every cell is one agent session, paid from the account's allowance or API credit, so start with
`--dry-run`, which prints the cell keys and their count and runs nothing.

`PREREGISTRATION.md` beside this file states what result would count as evidence, what would
falsify it, the exclusion rule and the stop conditions — **before** any run. A benchmark whose
success criterion is written after the numbers is a description of the numbers.
