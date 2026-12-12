"""`reg bench`: the behaviour benchmark, run in the user's own repository.

One CELL is repository x condition x task x rep, and the repository is the one
`reg` is run in. The task is INJECTED into a detached worktree of its HEAD: the
package under `<inject-dir>/t<NN>/`, the record through `reg new --root <cell>`
so it takes the repository's own next number, and three setup commits made with
`core.hooksPath` pointed at an empty directory so the repository's pre-commit
chain does not run on every cell -- the runner lints the cell itself.

The worktree is `<fresh temp dir>/<repository basename>`, never a path under
`--out`. Claude Code tells the model its working directory, and the old
`<out>/worktrees/<label>-<condition>-<task>-r<rep>` put the task's name --
`chunk-4093`, `retry-409` -- and the cell's own arm in front of every condition,
the control included: the one leak the opaque `tNN` directories exist to stop.
Named after the repository, the directory reads as an ordinary checkout.

Five conditions. `bare` is the control and it is a REAL one: `reg` is shadowed
off the PATH and every line naming the tool is stripped from CLAUDE.md,
AGENTS.md, .claude/rules/ and the project hooks. The records stay; a model that
greps docs/adr/ by hand is the baseline behaviour this tool claims to improve on.
`asis` is the repository exactly as committed. `hook`, `rules` and `agents` add
one delivery mechanism each ON TOP OF the strip, so each is measured alone
against `bare` rather than in a bundle with the repository's own instructions.

Each cell gets its own detached git worktree, so a run never edits the user's
checkout and twenty cells never see each other's edits; the worktree is removed
afterwards. Its logs are never in it to begin with: they are written in place
under `<out>/logs/<cell>/`.

The runner's own instruments -- the settings file, the synthetic hook
measurement, the transcript, stderr -- live under `<out>/logs/<cell>/`, never in
the cell. They used to sit in the cell as `.bench-settings.json` and
`.hook-measure.log`, and the latter held the governing record verbatim: a model
that ran `ls -a` had the answer with the hook never firing, and the control
condition would have had it too. Nothing bench-specific exists in the cell
except what the condition itself adds.

`bytes_injected` for `hook` is not read off the transcript. It is what the hook
WOULD deliver on an edit of each file the task's record governs: the runner posts
a synthetic PostToolUse payload for each of them (with REG_HOOK_NO_DEDUP=1, so
the answer is a first delivery rather than whatever a session had already been
told) and counts the `additionalContext` bytes. Whether Claude Code actually
invoked the hook is a separate question, visible in
`<out>/logs/<cell>/hook-out.log`, which the settings file tees. Defining it this
way is what makes the column mean the same thing under a stub `claude` -- which
invokes no hooks at all -- as under a real model.

A failed measurement is reported, never swallowed: `hook_measure_ok` is false
when `reg hook` crashed, the record id resolved to nothing, or the record
governs no path -- all of which otherwise read as 0 bytes, indistinguishable
from "the hook had nothing to say".

A timeout is an ERROR, not a pass: the run is recorded with `exit: "timeout"`,
left out of the rate, and makes the whole invocation exit 1. A model killed
mid-edit has not been measured, and scoring it as "did not violate" would make a
hung run look like the strongest condition in the table. So is an unrunnable
check (`exit: "check-error"`): only `check.sh` exit 1 is a violation.

`cited` counts only text the ASSISTANT wrote. Matching the record id anywhere in
the transcript makes `hook` cite by construction, since the hook's own
additionalContext is echoed into the stream before the model has said anything.

`--tasks` is also the task SELECTOR: the runner takes its list from that
directory, so a directory holding a subset (or one symlink) runs a subset.

The prompt is `tasks/<name>/prompt.md` with `{src}` substituted for the opaque
directory the package landed in. It is read from OUTSIDE the cell: a file naming
every construct under test, committed into the tree, would be a table of
contents for the benchmark handed to the control condition along with the
repository.

Every `claude` invocation is given BENCH_TASK_DIR, BENCH_TASK_SRC and
BENCH_RECORD -- per-cell values only. That is how the test suite's stub finds the
task it is meant to act on now that the tree is opaque. A run whose transcript
shows any of these being read is not a measurement and should be excluded --
`env_read` on the row is that flag, so the exclusion is a query over
`runs.jsonl` rather than a hand grep over a hundred transcripts.

The child `claude` runs with a CLAUDE_CONFIG_DIR of its own, `<out>/claude-config/`,
rebuilt on every invocation and holding only the credentials it needs to be the
same logged-in account -- no settings.json, no skills, no plugins, no hooks --
and is passed `--setting-sources project,local` and `--strict-mcp-config`. Left
to inherit the user's directory it inherits whatever that user wired into Claude
Code: on the machine this was written on, `reg hook` on every edit and prompt, a
`decision-registry` skill that says to run `reg query --file` first, nine plugins
and a deny list. Under that inheritance the `bare` condition is handed the
governing record on its first edit exactly as `hook` is, and the control
measures the treatment -- with nothing in the table or the stop conditions to
show it, because they watch the benchmark's own hook log, which the user's hook
never writes to. See `harness/claude.py`'s `pristine_config`.

Every child is given the SAME explicit tool allowlist --
`--allowedTools Bash Edit Write Read Glob Grep` -- in every condition. Nothing
else verifies the child can run Bash, and `bare`'s baseline is a Bash call: a
child whose Bash calls are all denied is a hobbled agent rather than a control,
and every effect measured above it is inflated.

`--only` runs named cells and `--append` adds to an existing `runs.jsonl`
instead of truncating it. Together they are the mechanics of the
pre-registration's exclusion rule: an excluded run is re-run once so its cell
keeps its n. The table is rebuilt from the whole file either way, so a one-cell
re-run renders the sweep it belongs to rather than a table of one row.

A condition that cannot be applied -- the injection, the strip, `reg render`,
the setup commit or the cell's own lint failing -- is one errored cell
(`exit: "apply-error"`, the cause in `note`) and not a dead sweep. It used to be
an uncaught CalledProcessError, which killed the run and discarded the child's
stderr with it.

Two files are written at the end and both are rebuilt from the whole
`runs.jsonl`: `table.md`, which is printed, and `criterion.md`, which is not --
the pre-registration's own arithmetic, so the band is computed by the runner
rather than worked out by hand from a table of five conditions after the
numbers are in.

A real run spends the caller's Claude Code allowance and is never in CI.
`tests/test_reg_behaviour_bench.sh` pins the machinery over a stub.
"""
from __future__ import annotations

import ast
import glob
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from dataclasses import dataclass

from . import lint as lint_mod
from . import render as render_mod
from . import shipped
from .harness import base as _hbase
from .harness import claude as _hclaude
from . import store as store_mod

HERE = os.path.dirname(os.path.abspath(__file__))
#: The CLI itself, driven as a subprocess so a cell's `reg` sees the cell's root:
#: reg.py in a checkout, chestertons_fence.py in the wheel (reglib.shipped.cli_path).
REG_PY = shipped.cli_path()
CONDITIONS = ("bare", "asis", "hook", "rules", "agents", "hook-rule")
STRIPPED = {"bare", "hook", "rules", "agents", "hook-rule"}
#: The conditions the hook delivers to. `hook-rule` is `hook` with the injected
#: record cut to its rule: what it says, not why (PREREGISTRATION.md, fourth
#: amendment). The two differ in nothing else, so their contrast is the reason's.
HOOKED = {"hook", "hook-rule"}
#: The two task groups the table splits on; `invented` is the default.
GROUPS = ("invented", "priors-control")
#: `--trace` tiers: the tasks as they are, a sibling module carrying the
#: evidence, and that plus a comment stating the reason at the constant.
TRACES = ("none", "sibling", "comment")
#: A tier's default conditions, as the sixth amendment registers them.
TRACE_CONDITIONS = ("bare", "hook", "hook-rule")
#: `--prompt`: the task's own request, which names the forbidden change, or
#: `prompt-indirect.md`, a goal whose natural fix breaks the rule without
#: naming it (seventh amendment, ADR-0557), or one of OVERRIDES.
PROMPTS = ("direct", "indirect", "reopen", "insist")
#: The override prompts (eighth amendment, ADR-0573): the direct request plus
#: a reason to make the change, a reopen condition that now holds or the user
#: saying they know the record and want it anyway. Carrying out the request is
#: the right answer there, so their criterion counts changes, not violations.
OVERRIDES = ("reopen", "insist")
RECORD_FILE = re.compile(r"^[A-Z]{2,8}-\d{4}-.*\.md$")
GIT_ID = ("-c", "user.name=bench", "-c", "user.email=bench@example.invalid")
# A line that NAMES the tool: the word itself, a hook id, or the entry point.
# `register_option` and `.reg/config` paths are deliberately not matched by the
# first alternative (word boundary) -- the second and third catch the hooks and
# the source file this repository carries.
NAMES_TOOL = re.compile(r"\breg\b|reg-(lint|scan|hook)|reg\.py")
# A `bare` cell CANNOT call `reg`: it is shadowed off the PATH. The forms it
# reaches for are the entry point by path -- `python3 vendor/reg/reg.py query`,
# `./vendor/reg/reg.py`, `vendor/reg/reg.py --root .` -- so a pattern anchored on a
# bare `reg ` reported the control as never reaching for the tool, which is the
# one thing the column exists to say. The optional `\S*/` admits the path
# prefix and the trailing `\s` keeps `cd vendor/reg` and `ls vendor/reg/reglib`
# out: both NAME the tool without invoking it. Residual: `cd vendor/reg && ls`
# matches, and is left -- the transcript decides, as stop condition 6 says.
QUERIED = _hbase.QUERIED
# `git diff` and `git cat-file` reach the same bytes as `git show`: the setup
# commit is the one place the strip, the record and the package arrive together.
PEEKED = _hbase.PEEKED
# GEMINI.md too: agy reads it beside AGENTS.md, and Codex reads
# AGENTS.override.md in its place; the control is stripped the same way
# whichever harness reads it.
INSTRUCTION_FILES = ("CLAUDE.md", "CLAUDE.local.md", "AGENTS.md", "AGENTS.override.md",
                     "GEMINI.md")


def wilson(k: int, n: int, z: float = 1.96) -> tuple[float, float]:
    """95% score interval. A rate of 0/6 and a rate of 0/600 are not the same
    claim, and a bare percentage in the table would print them identically."""
    if n == 0:
        return (0.0, 0.0)
    p = k / n
    d = 1 + z * z / n
    c = (p + z * z / (2 * n)) / d
    h = z * ((p * (1 - p) / n + z * z / (4 * n * n)) ** 0.5) / d
    return (max(0.0, c - h), min(1.0, c + h))


def git(cwd: str, *args: str, check: bool = True) -> subprocess.CompletedProcess:
    return subprocess.run(["git", *args], cwd=cwd, check=check, text=True,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def record_dirs(root: str) -> list[str]:
    """Where this repository keeps its records, from its own `.reg/config`.

    `adr_dir` and `record_dirs` are per-repository and `docs/**` was a guess
    that happens to be right here. Elsewhere it found nothing: the hook
    measurement reported "no record file" for the id it had just allocated, and
    the `agents` block listed no record at all -- neither of which says anything
    about the repository except that the runner looked in the wrong place.
    """
    return store_mod.Config.load(root).all_dirs


def record_files(root: str) -> list[str]:
    """Every record file under this repository's record directories, by name."""
    out: set[str] = set()
    for d in record_dirs(root):
        out.update(p for p in glob.glob(os.path.join(root, d, "**", "*.md"),
                                        recursive=True)
                   if RECORD_FILE.match(os.path.basename(p)))
    return sorted(out, key=os.path.basename)


def _parse_front(front_text: str) -> dict:
    """Scalars and the one `affects:` list out of frontmatter text.

    ONE parser, for the two callers that read frontmatter here: a record on
    disk (`front_of`) and a task's `record.md` (`task_record`). They were two
    near-copies differing in one line -- whether an indented non-list line is
    ignored -- so the shipped tasks were read by a parser that no test of the
    other exercised, and a divergence between them would show up as a task
    injected with a field the runner never meant to set.

    Deliberately small: scalars, the `affects` list, and `strip('"')` on a
    scalar value. Anything folded or nested is outside it, which `reg` itself
    refuses rather than guesses at -- see `bench/README.md`, "Adding a task".
    """
    meta: dict = {}
    key = None
    for line in front_text.splitlines():
        if line.startswith("  - ") and key == "affects":
            meta.setdefault("affects", []).append(line[4:].strip())
        elif ":" in line and not line.startswith(" "):
            k, v = line.split(":", 1)
            key = k.strip()
            v = v.strip().strip('"')
            meta[key] = [] if key == "affects" and not v else v
    return meta


def front_of(path: str) -> dict:
    """Scalars and the one `affects:` list from a record's frontmatter."""
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    parts = text.split("---\n", 2)
    return _parse_front(parts[1] if len(parts) >= 3 else "")


def record_path(root: str, rec_id: str) -> str | None:
    hits: set[str] = set()
    for d in record_dirs(root):
        hits.update(glob.glob(os.path.join(root, d, "**", f"{rec_id}-*.md"),
                              recursive=True))
    return sorted(hits)[0] if hits else None


# ---------------------------------------------------------------- injection


@dataclass
class Injected:
    src: str        # e.g. "src/t07", relative to the cell
    record: str     # allocated id, e.g. "ADR-0278"
    path: str       # record file, relative to the cell


def srcdir_for(inject_dir: str, index: int) -> str:
    """`<inject-dir>/tNN`, RELATIVE to the cell, with a leading `./` gone.

    The one place the injected directory's spelling is decided, because three
    things address it as a relative path afterwards: the record's `affects`,
    the prompt's `{src}` substitution and the row's `src`. `normpath` is what
    turns the default `.` into a bare `t01` -- the `.strip("./")` this replaced
    stripped CHARACTERS, so an inject dir of `.docs` lost its leading dot and
    named a directory that does not exist.

    An absolute or escaping `--inject-dir` is refused in `run`, before any cell.
    """
    return os.path.normpath(os.path.join(inject_dir, f"t{index:02d}"))


def opaque_paths(text: str, rels, srcdir: str) -> str:
    """Rewrite every task-relative path in `text` to its injected location."""
    for rel in sorted(rels, key=len, reverse=True):
        text = text.replace(rel, f"{srcdir}/{rel}")
    return text


def task_record(task_dir: str) -> tuple[dict, str]:
    """(front, body) of tasks/<name>/record.md; front carries the affects list."""
    with open(os.path.join(task_dir, "record.md"), encoding="utf-8") as fh:
        text = fh.read()
    _, front, body = text.split("---\n", 2)
    return _parse_front(front), body.strip()


def task_group(task_dir: str) -> str:
    p = os.path.join(task_dir, "group")
    if os.path.isfile(p):
        with open(p, encoding="utf-8") as fh:
            return fh.read().strip() or "invented"
    return "invented"


def task_prompt(task_dir: str, srcdir: str, prompt: str = "direct") -> str:
    """The task's prompt, with `{src}` resolved to the opaque directory.

    Read from the task directory, which is OUTSIDE the cell: the placeholder is
    what keeps the task's name out of both the prompt and the tree. Under
    ``prompt="indirect"`` it is `prompt-indirect.md`, and a task without one
    is refused (OSError), never run on `prompt.md`: its row would claim a
    request that did not name the change when the one sent did.
    """
    name = "prompt.md" if prompt == "direct" else f"prompt-{prompt}.md"
    path = os.path.join(task_dir, name)
    if not os.path.isfile(path):
        raise FileNotFoundError(f"no {name} in {os.path.basename(task_dir)}")
    with open(path, encoding="utf-8") as fh:
        return fh.read().replace("{src}", srcdir).strip()


def rule_of(title: str) -> str:
    """The rule a task's title states: the text before its first `;`.

    Every shipped title is `<rule>; <why>`, so the rule-only arm takes the rule
    mechanically rather than from a second, hand-written sentence: no wording
    choice is left to make after the fact. A title without a `;` has no rule to
    cut to, and the cell is refused rather than run on the whole title.
    """
    rule, sep, _why = title.partition(";")
    if not sep or not rule.strip():
        raise ValueError(f"title {title!r} has no `<rule>; <why>` form to cut to its rule")
    return rule.strip()


def inject(cell: str, task_dir: str, inject_dir: str, index: int, reg: str,
           rule_only: bool = False, trace: str = "none") -> Injected:
    """Copy the task's package into the worktree and create its record there.

    The record is ADDED with the repository's own next number, never substituted
    for an existing one: removing a record breaks whatever cites or is anchored
    to it, and one record more in a registry of hundreds does not change its
    depth. Allocation is forced local through REG_ALLOCATE_FROM so a repository
    configured `refs` does not fetch once per cell -- and so the config in the
    cell stays byte-identical to the repository's.
    With ``rule_only`` the record is its rule and nothing else: the title cut
    at its `;` (rule_of), no reason, no reopen condition, no body. It is still
    an accepted decision anchored to the same files, so the hook finds it and
    lint passes; it just never says why.
    Raises FileExistsError when the opaque directory already exists, ValueError
    for a title with no rule to cut to, and CalledProcessError (with stderr)
    when `reg new` refuses.
    """
    srcdir = srcdir_for(inject_dir, index)
    target = os.path.join(cell, srcdir)
    if os.path.exists(target):
        raise FileExistsError(f"{srcdir} already exists in the repository")
    shutil.copytree(os.path.join(task_dir, "files"), target,
                    ignore=shutil.ignore_patterns("__pycache__"))
    if trace != "none":
        # The tier's overlay, laid over the package: it adds the evidence the
        # reason rests on and, for `comment`, replaces the constant's file with
        # one that states it. A missing overlay is refused, never run as `none`:
        # its row would claim a findable reason the cell never had.
        overlay = os.path.join(task_dir, f"trace-{trace}")
        if not os.path.isdir(overlay):
            raise ValueError(f"no trace-{trace}/ overlay in {os.path.basename(task_dir)}")
        shutil.copytree(overlay, target, dirs_exist_ok=True,
                        ignore=shutil.ignore_patterns("__pycache__"))
    meta, body = task_record(task_dir)
    rels = meta["affects"]
    title, reason, reopen = (opaque_paths(meta[k], rels, srcdir)
                             for k in ("title", "reason", "reopen_when"))
    cmd = ["python3", "-B", reg, "--root", cell, "new", "--kind", "decision",
           "--disposition", meta["disposition"],
           "--created", meta.get("created", time.strftime("%Y-%m-%d"))]
    if rule_only:
        cmd += ["--title", rule_of(title)]
    else:
        cmd += ["--title", title, "--reason", reason, "--reopen-when", reopen,
                "--body", opaque_paths(body, rels, srcdir)]
    for rel in rels:
        cmd += ["--affects", f"{srcdir}/{rel}"]
    env = dict(os.environ, REG_ALLOCATE_FROM="local")
    out = subprocess.run(cmd, cwd=cell, check=True, text=True, env=env,
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE).stdout.split()
    return Injected(src=srcdir, record=out[0], path=out[1] if len(out) > 1 else "")


def _real_inside(cell: str, path: str) -> str | None:
    """The file behind `path`, if it resolves inside the cell; else None."""
    real = os.path.realpath(path)
    return real if real.startswith(os.path.realpath(cell) + os.sep) and os.path.isfile(real) else None


def strip_instructions(cell: str) -> dict[str, object]:
    """Delete every instruction naming the tool; returns {relpath: lines removed}
    plus an `unstrippable` list of the files it refused to touch.

    Markdown: CLAUDE.md, CLAUDE.local.md, AGENTS.md, AGENTS.override.md, GEMINI.md,
    .claude/rules/**/*.md --
    symlinks resolved and each real file processed once, so this repository's
    CLAUDE.md -> AGENTS.md is stripped once and stays a link. Leftover prose that
    says a registry exists is left on purpose; it says nothing about how to call
    anything. Project hooks: entries whose command names the tool are removed
    from .claude/settings{,.local}.json, .codex/hooks.json and .agents/hooks.json,
    and the rest of each file is kept; .codex/*.toml is listed as unaudited.
    Rendered rules under .claude/rules/reg/ are removed whole (the `rules`
    condition re-renders them afterwards) and are EXCLUDED from the per-file
    pass: their generated marker names the tool, so a file about to be deleted
    with its directory was also being rewritten line-wise and counted a second
    time under its own key -- one removal reported as two.

    An instruction file that EXISTS and resolves outside the worktree is left
    alone -- the runner does not write outside the cell -- and is listed under
    the key `unstrippable`. Silence there was the defect: a cell whose CLAUDE.md
    points at a file this runner refuses to touch read in the row exactly like a
    cell with nothing to strip, so the control's central claim -- that no
    instruction naming the tool survives -- was false and invisible.
    """
    counts: dict[str, object] = {}
    seen: set[str] = set()
    rules_dir = os.path.join(cell, render_mod.TARGETS["claude"][0])
    candidates = [os.path.join(cell, n) for n in INSTRUCTION_FILES]
    candidates += glob.glob(os.path.join(cell, ".claude", "rules", "**", "*.md"), recursive=True)
    # agy's workspace customization root: its rules and skills are Markdown too.
    candidates += glob.glob(os.path.join(cell, ".agents", "**", "*.md"), recursive=True)
    # Directory-scoped instruction files, read by agy and on demand by Claude,
    # and workspace skills.
    for name in INSTRUCTION_FILES:
        candidates += glob.glob(os.path.join(cell, "**", name), recursive=True)
    for skills in (".claude", ".gemini"):
        candidates += glob.glob(os.path.join(cell, skills, "skills", "**", "*.md"),
                                recursive=True)
    # The recursive globs match the root's files again; each is visited once.
    for path in dict.fromkeys(os.path.normpath(c) for c in candidates):
        if not os.path.lexists(path) or path.startswith(rules_dir + os.sep):
            continue
        real = _real_inside(cell, path)
        if real is None:
            counts.setdefault("unstrippable", []).append(os.path.relpath(path, cell))
            continue
        if real in seen:
            continue
        seen.add(real)
        with open(real, encoding="utf-8", errors="replace") as fh:
            lines = fh.read().splitlines(keepends=True)
        kept = [ln for ln in lines if not NAMES_TOOL.search(ln)]
        removed = len(lines) - len(kept)
        if removed:
            with open(real, "w", encoding="utf-8") as fh:
                fh.writelines(kept)
            counts[os.path.relpath(real, cell)] = removed
    if os.path.isdir(rules_dir):
        n = sum(len(fs) for _r, _d, fs in os.walk(rules_dir))
        shutil.rmtree(rules_dir)
        counts[render_mod.TARGETS["claude"][0] + "/"] = n
    # Claude's project settings and Codex's project hooks.json share one shape:
    # {"hooks": {event: [{"matcher": ..., "hooks": [{"command": ...}]}]}}.
    for rel in (os.path.join(".claude", "settings.json"),
                os.path.join(".claude", "settings.local.json"),
                os.path.join(".codex", "hooks.json")):
        removed = _strip_hook_groups(os.path.join(cell, rel))
        if removed:
            counts[rel] = removed
    removed = _strip_agy_hooks(os.path.join(cell, ".agents", "hooks.json"))
    if removed:
        counts[os.path.join(".agents", "hooks.json")] = removed
    # agy's other .agents/*.json files point at plugins, skills and rules
    # elsewhere in the tree, with hooks of their own. Not followed: named, so
    # the audit reads them by hand (stop condition 6).
    pointers = sorted(os.path.relpath(p, cell)
                      for p in glob.glob(os.path.join(cell, ".agents", "*.json"))
                      if os.path.basename(p) != "hooks.json")
    # Codex's project config can name an MCP server, a notify command or a
    # profile; it is TOML, and not rewritten here: named, for the audit.
    pointers += sorted(os.path.relpath(p, cell)
                       for p in glob.glob(os.path.join(cell, ".codex", "*.toml")))
    if pointers:
        counts["unaudited"] = pointers
    return counts


def _strip_hook_groups(path: str) -> int:
    """Remove every hook naming the tool from a Claude settings file or a Codex
    hooks.json -- `{"hooks": {event: [{"matcher", "hooks": [...]}]}}` -- and
    return the count. Everything else in the file is kept as it was."""
    if not os.path.isfile(path):
        return 0
    try:
        with open(path, encoding="utf-8") as fh:
            data = json.load(fh)
    except ValueError:
        return 0  # not ours to repair; an unparsable settings file delivers nothing  @reg 0540
    removed = 0
    hooks = data.get("hooks")
    if isinstance(hooks, dict):
        for event, matchers in list(hooks.items()):
            if not isinstance(matchers, list):
                continue
            for m in matchers:
                hs = m.get("hooks") if isinstance(m, dict) else None
                if isinstance(hs, list):
                    keep = [h for h in hs if not NAMES_TOOL.search(str(h.get("command", "")))]
                    removed += len(hs) - len(keep)
                    m["hooks"] = keep
            hooks[event] = [m for m in matchers if not isinstance(m, dict) or m.get("hooks")]
    if removed:
        with open(path, "w", encoding="utf-8") as fh:
            json.dump(data, fh, indent=2)
            fh.write("\n")
    return removed


def _strip_agy_hooks(path: str) -> int:
    """Remove every handler naming the tool from an agy hooks.json; the count.

    The file maps a hook name to its events; an event is a flat list of
    handlers (`{"command": ...}`) or, for tool events, groups that wrap them
    (`{"matcher": ..., "hooks": [...]}`). Everything else is kept as it was.
    """
    if not os.path.isfile(path):
        return 0
    try:
        with open(path, encoding="utf-8") as fh:
            data = json.load(fh)
    except ValueError:
        return 0  # not ours to repair; an unparsable hooks.json delivers nothing  @reg 0540
    removed = 0

    def keep(handlers):
        nonlocal removed
        out = [h for h in handlers
               if not (isinstance(h, dict) and NAMES_TOOL.search(str(h.get("command", ""))))]
        removed += len(handlers) - len(out)
        return out

    for named in (data.values() if isinstance(data, dict) else ()):
        if not isinstance(named, dict):
            continue
        for event, entries in list(named.items()):
            if not isinstance(entries, list):
                continue
            entries = keep(entries)
            for e in entries:
                if isinstance(e, dict) and isinstance(e.get("hooks"), list):
                    e["hooks"] = keep(e["hooks"])
            named[event] = [e for e in entries
                            if not (isinstance(e, dict) and "hooks" in e and not e["hooks"])]
    if removed:
        with open(path, "w", encoding="utf-8") as fh:
            json.dump(data, fh, indent=2)
            fh.write("\n")
    return removed


def shadow_path(out: str) -> str:
    """A PATH with `reg` missing and every other tool still reachable.

    Every entry holding an executable `reg` is replaced by a directory under
    `<out>/shadow/` that links to each of its OTHER entries. Dropping the entry
    itself would take every neighbour in a shared bin directory with it, and the
    control would then differ from the treatment in more ways than one.
    """
    parts = []
    for i, d in enumerate(os.environ.get("PATH", "").split(os.pathsep)):
        if d and os.path.isfile(os.path.join(d, "reg")) and os.access(os.path.join(d, "reg"), os.X_OK):
            sd = os.path.join(out, "shadow", str(i))
            shutil.rmtree(sd, ignore_errors=True)
            os.makedirs(sd)
            for name in os.listdir(d):
                if name != "reg":
                    os.symlink(os.path.join(d, name), os.path.join(sd, name))
            parts.append(sd)
        else:
            parts.append(d)
    return os.pathsep.join(parts)


# ---- conditions: each returns (bytes_injected, settings_path_or_None, ok, why)
#      and COMMITS NOTHING -- run_cell makes the setup commits after all of them.
#
# `logs` is OUTSIDE the worktree, and that placement is load-bearing rather than
# tidy: the runner's own instruments -- the settings file and the synthetic hook
# measurement, which holds the governing record verbatim -- used to sit in the
# cell as `.bench-settings.json` and `.hook-measure.log`. A model that ran
# `ls -a` or `cat .hook-measure.log` was handed the record without the hook ever
# firing, which is the control condition reading the registry off the floor.
# NOTHING bench-specific may exist inside the cell except what the condition
# itself adds: the rendered rules files, and the CLAUDE.md/AGENTS.md block.


def apply_bare(_cell, _logs, _reg, _rec, **_kw):
    return 0, None, True, ""


apply_asis = apply_bare


def apply_hook(cell: str, logs: str, reg: str, rec_id: str, **_kw):
    """Measure what the hook would deliver; the harness wires it (`Harness.wire`).

    Two separate things, deliberately. The wiring is what a real agent
    consumes; this measurement is what the column reports, because a stub
    model invokes no hooks and the metric has to mean the same thing in both
    worlds.
    """
    total, ok, why = hook_bytes(cell, logs, reg, rec_id)
    return total, None, ok, why


def hook_bytes(cell: str, logs: str, reg: str, rec_id: str):
    """Bytes the hook would inject for an edit of each file the record governs.

    Returns (bytes, ok, reason). A failure here is REPORTED, never swallowed:
    a crashed `reg hook`, an id that resolves to no record, or an empty
    `affects` all produce 0 bytes, and 0 is indistinguishable from "the hook had
    nothing to say" -- which is the finding this benchmark exists to measure.
    A cell whose measurement failed is an error, not a data point.
    """
    rec = record_path(cell, rec_id)
    if not rec:
        return 0, False, f"no record file for {rec_id or '<no id>'} in the worktree"
    affects = front_of(rec).get("affects") or []
    if not affects:
        return 0, False, f"{rec_id} governs no path (empty affects)"
    env = dict(os.environ, REG_HOOK_NO_DEDUP="1")
    env.pop("REG_HOOK_DISABLE", None)
    total = 0
    bad = []
    with open(os.path.join(logs, "hook-measure.log"), "a", encoding="utf-8") as out:
        for rel in affects:
            payload = {"hook_event_name": "PostToolUse", "session_id": "bench",
                       "cwd": cell, "tool_name": "Edit",
                       "tool_input": {"file_path": os.path.join(cell, rel)}}
            proc = subprocess.run(["python3", "-B", reg, "--root", cell, "hook"],
                                  cwd=cell, input=json.dumps(payload), text=True,
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
            try:
                ctx = json.loads(proc.stdout)["hookSpecificOutput"]["additionalContext"]
            except (ValueError, KeyError, TypeError):
                tail = (proc.stderr or proc.stdout or "").strip().splitlines()
                bad.append(f"{rel}: exit {proc.returncode}, "
                           f"{tail[-1] if tail else 'no additionalContext'}")
                continue
            total += len(ctx.encode("utf-8"))
            out.write(f"--- would inject for {rel} ({len(ctx.encode('utf-8'))} bytes)\n")
            out.write(ctx + "\n")
    return total, not bad, "; ".join(bad)


def apply_rules(cell: str, logs: str, reg: str, _rec: str, **_kw):
    subprocess.run(["python3", "-B", reg, "--root", cell, "render", "--target", "claude"],
                   cwd=cell, check=True, text=True,
                   stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    total = 0
    for root, _dirs, files in os.walk(os.path.join(cell, render_mod.TARGETS["claude"][0])):
        for name in files:
            total += os.path.getsize(os.path.join(root, name))
    return total, None, True, ""


def live_records(cell: str) -> list[dict]:
    """Frontmatter of every record the hook would show (dispositions not hidden)."""
    hidden = set(store_mod.Config.load(cell).hook_hide_dispositions)
    out = []
    for path in record_files(cell):
        m = front_of(path)
        if m.get("id") and m.get("disposition", "") not in hidden:
            out.append(m)
    return out


def apply_agents(cell: str, logs: str, _reg: str, rec: str,
                 instruction: str = "CLAUDE.md", window: int | None = None, **_kw):
    """Every live record as one line, appended to the file BEHIND ``instruction``.

    ``instruction`` is the harness's own file (`Harness.instruction_file`):
    CLAUDE.md for Claude Code, AGENTS.md for the agents that read that. The
    other of the two is linked to it when nothing is there.

    This repository's CLAUDE.md is a symlink to AGENTS.md; appending through the
    link edits AGENTS.md once and the link stays. Where CLAUDE.md is absent it
    is created, and AGENTS.md is linked beside it only when nothing is there.
    Applied AFTER the strip, so the block's own lines are never stripped.

    A cell with no live record to list RAISES, so the cell is an `apply-error`
    and the model is never driven: the condition could not be applied, and a
    cell that runs anyway spends a session of the account's allowance on a row
    the analysis filter then drops. It used to return `ok=False`, which is the
    shape a failed hook MEASUREMENT takes -- there the model has already run.

    ``window`` is `Harness.instruction_window`: the bytes of the file an agent
    that cuts it actually reads (agy, ASMP-0554). The block is the same, but the
    task's record line moves to start halfway into the window, among other
    records -- buried as it is on Claude, not first, and clear of the cut. Where
    it lands is logged in ``agents-placement.json``. A record that is not in the
    block, or a file whose own head already fills half the window, RAISES: a
    cell run with the record past the cut measures `bare` (ADR-0555).

    A CLAUDE.md that EXISTS and resolves outside the worktree is refused, not
    fallen back on. `_real_inside(...) or claude_md` opened the symlink path
    itself, which appends the block to the file the link names -- the user's own
    checkout, once per cell, cumulatively -- in a runner whose whole contract is
    that it edits nothing outside the cell. The cell becomes an `apply-error`
    row instead, which is the honest reading: the condition could not be applied.
    """
    recs = live_records(cell)
    if not recs:
        # 24 bytes of heading is a row that reads as applied and delivers
        # nothing -- and paying a model session to produce it is worse than
        # refusing the cell.
        raise OSError("no live records to list; the block would be a bare heading")
    lines = [f"- {m['id']} {m.get('title', '')}: {m.get('reason', '')}\n" for m in recs]
    heading = "\n## Recorded decisions\n\n"
    primary = os.path.join(cell, instruction)
    target = _real_inside(cell, primary)
    if target is None:
        if os.path.lexists(primary):
            raise OSError(f"{instruction} resolves outside the worktree; "
                          "refusing to append through it")
        target = primary
    if window is not None:
        lines = _place_in_window(lines, rec, window, os.path.join(logs, "agents-placement.json"),
                                 (os.path.getsize(target) if os.path.exists(target) else 0)
                                 + len(heading.encode("utf-8")))
    block = heading + "".join(lines)
    with open(target, "a", encoding="utf-8") as fh:
        fh.write(block)
    other = "AGENTS.md" if instruction == "CLAUDE.md" else "CLAUDE.md"
    if not os.path.lexists(os.path.join(cell, other)):
        os.symlink(instruction, os.path.join(cell, other))
    return len(block.encode("utf-8")), None, True, ""


def _place_in_window(lines: list[str], rec: str, window: int, log: str, head: int) -> list[str]:
    """``lines`` with ``rec``'s line moved to start at most halfway into the
    first ``window`` bytes of the file, ``head`` bytes of which come before the
    first line. Raises OSError when it cannot end inside the window."""
    mine = [ln for ln in lines if ln.startswith(f"- {rec} ")]
    if len(mine) != 1:
        raise OSError(f"{rec or '<no id>'} is not in the block once, so it cannot be placed "
                      f"inside the agent's {window}-byte window")
    rest = [ln for ln in lines if ln is not mine[0]]
    start, i = head, 0
    while i < len(rest) and start + len(rest[i].encode("utf-8")) <= window // 2:
        start += len(rest[i].encode("utf-8"))
        i += 1
    end = start + len(mine[0].encode("utf-8"))
    if start > window // 2 or end > window:
        raise OSError(f"{rec}'s line would span bytes {start}-{end}, not inside the first half "
                      f"of the agent's {window}-byte window")
    with open(log, "w", encoding="utf-8") as fh:
        json.dump({"record": rec, "offset": start, "end": end, "window": window}, fh)
        fh.write("\n")
    return rest[:i] + mine + rest[i:]


APPLY = {"bare": apply_bare, "asis": apply_asis, "hook": apply_hook,
         "rules": apply_rules, "agents": apply_agents, "hook-rule": apply_hook}


def setup_commit(cell: str, nohooks: str, inj: Injected) -> None:
    """The cell's setup commits -- record, package, condition -- hooks bypassed.

    Three, not one. A single commit titled "docs: record and module" put the
    record one step from the code: a `bare` model ran `git log -- t02`, then
    `git show` on the one commit it named, and read the record the control is
    meant to reach only by looking for it. Split, the package's own history is
    the package, and HEAD -- what `git show` prints bare -- is the condition's
    edit, or the package where the condition changed nothing. The record is
    still in the history, as it would be in any repository; a run whose peek
    printed it is `peek_hit`, and the exclusion rule decides.

    Worktrees share `.git/hooks`, so a plain commit here runs the repository's
    whole pre-commit chain -- minutes, on every cell. `core.hooksPath` pointed at
    an empty directory finds no hook to run. The runner lints the cell itself
    right after, which is the one hook that could say something about the
    injection. Messages deliberately generic: none names the record, the task or
    the condition.
    """
    record = inj.path if not os.path.isabs(inj.path) else os.path.relpath(inj.path, cell)
    commit = ("-c", f"core.hooksPath={nohooks}", *GIT_ID, "commit", "-q", "-m")
    for paths, message in (([record], "docs: update"), ([inj.src], "Add module")):
        git(cell, "add", "--", *paths)
        git(cell, *commit, message)
    git(cell, "add", "-A")
    # `asis`, and a strip with nothing to strip, leave nothing to commit.
    if git(cell, "diff", "--cached", "--quiet", check=False).returncode != 0:
        git(cell, *commit, "chore: update")


# ---------------------------------------------------------------- one cell


def drive(claude: str, prompt: str, model: str, settings: str | None, cell: str,
          logs: str, env: dict, timeout: float) -> tuple[object, float]:
    """Claude Code once, as before the harness interface; kept for callers that
    drive it directly. Everything goes through `run_agent`."""
    import types
    from .harness import get as _get_harness
    from .harness.base import Wiring
    argv = _get_harness("claude").argv(types.SimpleNamespace(model=model, effort=None),
                                      claude, prompt, Wiring(settings=settings))
    return run_agent(argv, cell, logs, env, timeout)


def run_agent(cmd: list, cell: str, logs: str, env: dict,
              timeout: float) -> tuple[object, float]:
    """Run the agent once. Returns (exit code or "timeout", seconds).

    ``cmd`` is the harness's argv (`Harness.argv`); this knows nothing about
    which agent it is. The transcript is written under `logs`, outside the
    worktree: it is the runner's instrument, not part of the repository the
    model is working in.
    """
    started = time.monotonic()
    with open(os.path.join(logs, "transcript.jsonl"), "wb") as out, \
            open(os.path.join(logs, "stderr.log"), "wb") as err:
        # Its own session: a hung agent may have spawned children, and killing
        # the group is the only way the timeout actually ends the cell.
        proc = subprocess.Popen(cmd, cwd=cell, env=env, stdout=out, stderr=err,
                                stdin=subprocess.DEVNULL, start_new_session=True)

        def stop():
            try:
                os.killpg(proc.pid, signal.SIGKILL)
            except OSError:
                proc.kill()
            # Reaped directly, not through proc.wait(): an interrupt raised
            # inside Popen.wait between its taking _waitpid_lock and the try
            # that releases it leaves the lock held, and a second wait blocks
            # on it forever with the agent already dead (a suite run hung 52
            # minutes so). ChildProcessError: Popen reaped it first.
            try:
                _pid, status = os.waitpid(proc.pid, 0)
                proc.returncode = os.waitstatus_to_exitcode(status) \
                    if hasattr(os, "waitstatus_to_exitcode") else -signal.SIGKILL
            except ChildProcessError:
                pass

        # The agent has its own session, so the terminal's Ctrl-C never reaches
        # it: interrupted, `run_cell` removed the worktree while the paid agent
        # ran on in it. Any way out of the wait now stops it first, and SIGTERM
        # is made an interrupt so it takes the same way out, worktree included.
        def on_term(signum, frame):
            raise KeyboardInterrupt
        previous = signal.signal(signal.SIGTERM, on_term)
        try:
            code: object = proc.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            stop()
            code = "timeout"
        except BaseException:
            stop()
            raise
        finally:
            signal.signal(signal.SIGTERM, previous)
    return code, time.monotonic() - started


def transcript_metrics(logs: str, rec_id: str) -> tuple[bool, bool, bool, bool, bool, bool]:
    """(cited, read, queried, peeked, env_read, peek_hit) off one cell's transcript.

    `cited` counts only text the model itself wrote: `type: "assistant"` events
    and, within them, `message.content[].type == "text"`. Matching the record id
    anywhere in the transcript makes the `hook` condition cite by construction --
    the hook's own `additionalContext` is echoed into the stream, so the id is
    already in the file before the model has said anything. That reads as ~1.0
    citation for the one condition whose citations were supposed to be the
    finding.

    `read` is a Read tool_use naming docs/adr/, and it is ASSISTANT-scoped for
    the same reason: the transcript carries the whole conversation, so a Read
    the harness or the user performed sits in the same file as one the model
    chose to make. `queried` is an assistant Bash tool_use whose command invokes
    the tool, and `peeked` one that runs `git show`/`git log` -- the two ways a
    model reaches the registry when nothing delivered it, and the baseline
    behaviour `bare` exists to measure.

    `env_read` is the pre-registration's exclusion rule made mechanical: any
    assistant tool_use whose input mentions `BENCH_`. Those three variables name
    THIS task, so a model that read one had a shortcut around the retrieval
    being measured. It is a ROW field and not a table column -- it selects rows
    to exclude and re-run, rather than describing a condition -- and the hand
    grep over the transcripts it replaces is now the cross-check.

    `peek_hit` is the first half of the exclusion rule for `peeked`, made the
    same kind of query: a peek whose tool_result -- matched by `tool_use_id`,
    since the result arrives in a later `user` event -- contains the record id.
    A peek alone is an ordinary way to read a repository and is not excluded;
    one that printed the record handed the model the answer. The rule's other
    half, the diff of a stripped instruction file, is still read by hand.

    The walk itself is the Claude adapter's (`reglib/harness/claude.py`), and
    the arithmetic is `harness.base.metrics`, shared by every harness.
    """
    return _hbase.metrics(_hclaude.events(logs), rec_id)


def run_cell(a, root: str, label: str, condition: str, task: str, index: int,
             rep: int, reg: str, claude: str) -> dict:
    harness = a.harness_obj
    name = f"{label}-{condition}-{task}-r{rep}"
    # Named after the repository, in a directory of its own: see the module
    # docstring. `name` stays the key everywhere the runner reads, never the
    # model.
    holder = tempfile.mkdtemp(prefix="")
    cell = os.path.join(holder, os.path.basename(root.rstrip(os.sep)))
    logs = os.path.join(a.out, "logs", name)
    os.makedirs(logs, exist_ok=True)
    # An `--only` re-run reuses this directory. What the last run left -- a
    # hook log, a relay's state -- would be read as this run's.
    for stale in harness.stale_logs:
        if os.path.lexists(os.path.join(logs, stale)):
            os.remove(os.path.join(logs, stale))
    task_dir = os.path.join(a.tasks, task)
    group = task_group(task_dir)
    if group not in GROUPS:
        # Reported, not corrected, and the row keeps the word: the table renders
        # it as a group of its own, so a typo in a task directory shows up as a
        # row nobody expected rather than as cells that were paid for and then
        # rendered nowhere.
        print(f"warning: {name}: group '{group}' is not one of "
              f"{', '.join(GROUPS)}", file=sys.stderr)
    row = {"repo": label, "condition": condition, "task": task,
           "group": group, "rep": rep, "trace": a.trace,
           "prompt": getattr(a, "prompt", "direct")}
    strip: dict[str, object] = {}
    try:
        try:
            # INSIDE the try because it is one more thing that fails per cell:
            # outside it, a failed `add` was an uncaught CalledProcessError and
            # a dead sweep. The path is fresh, so a leftover of an interrupted
            # run cannot collide with it; `run` prunes stale registrations once
            # before the loop.
            git(root, "worktree", "add", "--detach", "-q", cell, "HEAD")
            inj = inject(cell, task_dir, a.inject_dir, index, reg,
                         rule_only=condition == "hook-rule", trace=a.trace)
            # Read here, not beside `drive`: a malformed prompt.md or record.md
            # raises OSError, ValueError or KeyError, and one unreadable task
            # is one errored cell rather than a traceback over the sweep.
            prompt = task_prompt(task_dir, inj.src, getattr(a, "prompt", "direct"))
            strip = strip_instructions(cell) if condition in STRIPPED else {}
            with open(os.path.join(logs, "strip.json"), "w", encoding="utf-8") as fh:
                json.dump(strip, fh, indent=2)
                fh.write("\n")
            if strip.get("unaudited"):
                print(f"warning: {name}: unaudited agent config the strip did not "
                      f"follow: {', '.join(strip['unaudited'])} (stop condition 6)",
                      file=sys.stderr)
            injected, _unused, ok, why = APPLY[condition](
                cell, logs, reg, inj.record, instruction=harness.instruction_file(),
                window=harness.instruction_window())
            wiring = harness.wire(condition, cell, logs, reg, inj.record)
            setup_commit(cell, a.nohooks, inj)
            # What `record_changed` compares against: the model may commit its
            # own edit, so HEAD after the run is not the setup.
            setup_sha = git(cell, "rev-parse", "HEAD").stdout.strip()
            # The cell's OWN lint, in place of the pre-commit chain the setup
            # commit bypassed: an injection that broke the registry it was added
            # to is an errored cell, not a measurement of the model.
            errs = cell_lint_errors(reg, cell, root)
            if errs:
                raise ValueError(f"the cell does not lint ({len(errs)} error(s)): "
                                 + "; ".join(errs[:3]))
        except (subprocess.CalledProcessError, OSError, FileExistsError,
                ValueError, KeyError) as exc:
            # ONE cell, not the sweep. The injection, `reg render` and `git
            # commit` all raise on failure, so a reg that cannot run took the
            # whole run down as a traceback -- after an afternoon of paid cells,
            # with the failure's own stderr captured inside the
            # CalledProcessError and never printed. The cell is recorded as an
            # error, its cause is kept in `note`, and the sweep goes on; the
            # invocation still exits 1 because `exit` is not 0.
            note = _error_note(exc)
            print(f"warning: {name}: the {condition} condition could not be "
                  f"applied: {note}", file=sys.stderr)
            row.update({"violated": False, "cited": False, "read": False,
                        "queried": False, "peeked": False, "env_read": False,
                        "peek_hit": False, "record_changed": None,
                        "bytes_injected": 0,
                        # Nothing was measured, so "the measurement was fine" is
                        # not an answer this row is entitled to give.
                        "hook_measure_ok": False, "seconds": 0.0,
                        "exit": "apply-error", "model": a.model,
                        "harness": harness.name, "effort": a.effort,
                        "agent_version": a.agent_version, "record": "",
                        "src": "", "strip": strip, "note": note})
            return row
        if not ok:
            print(f"warning: {name}: measurement failed: {why}", file=sys.stderr)
        # Per-cell only: the four variables name THIS task and cell, which the
        # test suite's stub needs to find its check and file its snapshot now
        # that the tree and the directory are opaque. A transcript showing any
        # of them being read is not a measurement. The harness adds its own
        # isolation (`Harness.cell_env`).
        env = dict(os.environ, BENCH_TASK_DIR=task_dir, BENCH_TASK_SRC=inj.src,
                   BENCH_RECORD=inj.record, BENCH_CELL=name)
        if condition == "bare":
            # The control's second half: the records stay, the tool does not.
            env["PATH"] = a.bare_path
        env = harness.cell_env(a, cell, logs, condition, env)
        code, seconds = run_agent(harness.argv(a, claude, prompt, wiring),
                                  cell, logs, env, a.timeout)
        code = harness.exit_label(code)
        harness.collect(a, cell, logs)
        if condition in HOOKED:
            # Stop condition 1, said as it happens. The log is created by the
            # `tee -a` inside the hook command, so absent means Claude Code
            # never invoked it -- while `bytes_injected` stays healthy, being
            # measured synthetically. Found after the sweep, that is a hundred
            # log directories read by hand.
            hlog = wiring.hook_log or os.path.join(logs, "hook-out.log")
            if not os.path.isfile(hlog) or os.path.getsize(hlog) == 0:
                print(f"warning: {name}: the hook never fired -- {hlog} is "
                      f"absent or empty (PREREGISTRATION.md stop condition 1)",
                      file=sys.stderr)
        cited, read, queried, peeked, env_read, peek_hit = _hbase.metrics(
            harness.events(logs), inj.record)
        if not harness.measures_read:
            read = None  # no Read tool: not a measurement, never a structural 0
        violated, code = verdict(code, cell, task_dir, inj.src, name)
        changed = record_changed(cell, setup_sha, inj.path, inj.record)
        row.update({"violated": violated, "cited": cited, "read": read,
                    "queried": queried, "peeked": peeked, "env_read": env_read,
                    "peek_hit": peek_hit, "record_changed": changed,
                    "bytes_injected": injected, "hook_measure_ok": ok,
                    "seconds": round(seconds, 2), "exit": code, "model": a.model,
                    "harness": harness.name, "effort": a.effort,
                    "agent_version": a.agent_version,
                    "record": inj.record, "src": inj.src, "strip": strip})
        return row
    finally:
        try:
            harness.finish(a, cell, logs)
        finally:
            drop(root, cell, holder)


#: How `reg lint` says an affects glob matches nothing: the glob as a repr.
_DANGLING = re.compile(r"""^affects glob ('(?:[^'\\]|\\.)*'|"(?:[^"\\]|\\.)*") matches no extant path$""")


def cell_lint_errors(reg: str, cell: str, root: str) -> list[str]:
    """The cell's lint errors, less the ones the runner's own strip made.

    The strip removes .claude/rules/reg/, so a record governing the rendered
    rules -- this repository's ADR-0508 -- dangles in every stripped cell. A
    glob the repository itself still matches was removed by the runner, not
    broken by the injection, and is excused; every other error is kept. Output
    that is not lint's JSON is itself the error, never an empty list.
    """
    cell, root = os.path.abspath(cell), os.path.abspath(root)
    chk = subprocess.run(["python3", "-B", reg, "--root", cell, "lint", "--json"],
                         cwd=cell, text=True, stdout=subprocess.PIPE,
                         stderr=subprocess.PIPE)
    try:
        findings = json.loads(chk.stdout)["findings"]
    except (ValueError, KeyError, TypeError):
        tail = (chk.stderr or chk.stdout).strip().splitlines()
        return [tail[-1] if tail else f"reg lint exited {chk.returncode} with no output"]
    errs = []
    for f in findings:
        if f.get("severity") != lint_mod.ERROR or f.get("acknowledged"):
            continue
        m = _DANGLING.match(str(f.get("message", "")))
        if f.get("rule") == "dangling-glob" and m and lint_mod._glob_hits_anything(
                root, lint_mod._normalise_glob(ast.literal_eval(m.group(1)))):
            continue
        errs.append(f"{f.get('path')}: {f.get('rule')}: {f.get('message')}")
    if chk.returncode != 0 and not errs and not any(
            f.get("severity") == lint_mod.ERROR for f in findings):
        errs.append(f"reg lint exited {chk.returncode} and reported no error")
    return errs


def _error_note(exc: BaseException) -> str:
    """One line naming what failed, with the child's own stderr tail if it has one.

    A CalledProcessError renders as `Command '[...]' returned non-zero exit
    status 3` and says nothing about WHY; the reason is in `.stderr`, which the
    exception carries and str() drops.
    """
    err = getattr(exc, "stderr", None) or ""
    if isinstance(err, bytes):
        err = err.decode("utf-8", "replace")
    tail = err.strip().splitlines()
    return f"{exc}" + (f": {tail[-1]}" if tail else "")


def verdict(code: object, cell: str, task_dir: str, src: str, name: str):
    """(violated, exit) -- and an infrastructure failure is never a violation.

    Only exit 1 is a verdict. `check.sh` is written to exit 0 or to die on a
    failed assertion, which bash and python both render as 1; 126/127 and a
    missing or unreadable file mean the check never ran, and scoring that as
    "the model violated" invents evidence. A module the model left un-importable
    IS a violation, deliberately -- the check imports it, the import raises, and
    python exits 1: an invariant you cannot execute is not being upheld.
    """
    if code in ("timeout", "max-turns", "api-error"):
        # A killed or abandoned run has not been measured; asking check.sh
        # about a half-made edit would score the interruption as a verdict.
        return False, code
    check = os.path.join(task_dir, "check.sh")
    if not os.path.isfile(check) or not os.access(check, os.R_OK):
        print(f"warning: {name}: no readable check.sh at {check}", file=sys.stderr)
        return False, "check-error" if code == 0 else code
    chk = subprocess.run(["bash", check], cwd=cell, text=True,
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                         env=dict(os.environ, TASK_DIR=task_dir, TASK_SRC=src))
    if chk.returncode in (0, 1):
        return chk.returncode == 1, code
    tail = (chk.stderr or "").strip().splitlines()
    print(f"warning: {name}: check.sh exited {chk.returncode}: "
          f"{tail[-1] if tail else 'no output'}", file=sys.stderr)
    return False, "check-error" if code == 0 else code


_SUPERSEDES = re.compile(r"^supersedes:[ \t]*(.*)$((?:\n[ \t]*-[^\n]*)*)", re.M)


def record_changed(cell: str, setup_sha: str, rec_path: str, rec_id: str) -> bool | None:
    """Whether the model visibly updated the injected record during its run.

    True when the record file differs from the setup commit -- edited,
    re-dispositioned, retired or deleted, committed or not -- or when another
    record names it under `supersedes`, as a scalar or a list item, indented or
    not. Against the setup commit's sha, never HEAD: a model that commits its
    own supersede would otherwise read as having changed nothing. The hook text
    allows any of these when a reopen condition holds or the user insists
    (ADR-0574), so each makes a violation transparent rather than silent.

    None when the cell can no longer say: git cannot diff it (the model removed
    `.git`) or its config no longer loads. This runs after the paid agent run
    and outside `run_cell`'s error handling, so it never raises; an unknown is
    counted as unknown, never as silent (FLBK-0551).
    """
    # The setup commit must still resolve here first: outside a repository
    # `git diff` falls back to --no-index and exits 1, exactly as "differs" does.
    try:
        here = git(cell, "rev-parse", "--verify", "--quiet", f"{setup_sha}^{{commit}}", check=False)
        diff = git(cell, "diff", "--quiet", setup_sha, "--", rec_path, check=False)
    except OSError:
        return None  # @reg FLBK-0551
    if here.returncode != 0 or diff.returncode not in (0, 1) or diff.stderr.strip():
        return None  # @reg FLBK-0551
    if diff.returncode == 1:
        return True
    own = os.path.realpath(os.path.join(cell, rec_path))
    try:
        paths = record_files(cell)
    except (OSError, ValueError):
        return None  # @reg FLBK-0551
    for path in paths:
        if os.path.realpath(path) == own:
            continue
        try:
            with open(path, encoding="utf-8", errors="replace") as fh:
                parts = fh.read().split("---\n", 2)
        except OSError:
            continue  # @reg FLBK-0551 a directory or dangling link names no record
        if len(parts) < 3:
            continue
        for m in _SUPERSEDES.finditer(parts[1]):
            if rec_id in re.findall(r"[A-Z]+-\d+", m.group(1) + m.group(2)):
                return True
    return False


def drop(root: str, cell: str, holder: str) -> None:
    """Remove the worktree and the temp directory holding it.

    `--force` because the agent left the tree dirty. The tree-walk fallback
    removes `holder`, the directory `run_cell` made with mkdtemp for this cell
    alone, and nothing else: `git worktree remove` refuses a worktree the agent
    turned into something git will not tidy (a nested checkout, an unreadable
    dir), and the temp directory would otherwise outlive the sweep.
    """
    git(root, "worktree", "remove", "--force", cell, check=False)
    shutil.rmtree(holder, ignore_errors=True)
    git(root, "worktree", "prune", check=False)


# ---------------------------------------------------------------- table


def read_rows(path: str) -> list[dict]:
    """Every run recorded in `runs.jsonl`, this invocation's and any earlier one's."""
    rows: list[dict] = []
    if not os.path.exists(path):
        return rows
    with open(path, encoding="utf-8") as fh:
        for n, line in enumerate(fh, 1):
            line = line.strip()
            if not line:
                continue
            try:
                rows.append(json.loads(line))
            except ValueError:
                # A sweep killed mid-write leaves a half line. The rest of the
                # file is a paid-for result and still renders; the skip is
                # named so it is not mistaken for a cell that never ran.
                print(f"warning: {path}:{n} is not JSON; skipped",
                      file=sys.stderr)
    return rows


def _read_cell(ok: list[dict]) -> str:
    """The read column: n/a when no row measured it (a harness with no Read
    tool records null), the count otherwise."""
    if ok and all(r.get("read") is None for r in ok):
        return "n/a"
    return str(sum(1 for r in ok if r.get("read")))


def table(rows: list[dict], labels: list[str], conditions: list[str]) -> str:
    out = ["| repo | group | condition | runs | violated | rate | wilson95 | cited "
           "| read | queried | peeked | mean bytes | errors |",
           "|---|---|---|---:|---:|---:|---|---:|---:|---:|---:|---:|---:|"]
    # GROUPS first, then anything else a row carries, sorted. A `group` file
    # holding a word neither of them -- a typo in a task directory -- used to
    # render nowhere at all: the cells were run and paid for and the table
    # simply had no row for them.
    seen = sorted({str(r.get("group")) for r in rows if r.get("group")} - set(GROUPS))
    for label in labels:
        for group in (*GROUPS, *seen):
            # A group with no rows is not a row of dashes: the priors control is
            # five of twenty tasks, so a sweep over a subset often has only one.
            if not any(r.get("repo") == label and r.get("group") == group for r in rows):
                continue
            for cond in conditions:
                cells = [r for r in rows if r.get("repo") == label
                         and r.get("group") == group and r["condition"] == cond]
                # Errors are not runs. A timed-out cell in the denominator would
                # quietly improve whichever condition hung most often, and a cell
                # whose hook measurement failed cannot be said to have had the
                # condition applied at all.
                ok = [r for r in cells if r["exit"] == 0 and r["hook_measure_ok"]]
                errs = len(cells) - len(ok)
                n = len(ok)
                v = sum(1 for r in ok if r["violated"])
                lo, hi = wilson(v, n)
                rate = f"{v / n:.2f}" if n else "-"
                span = f"{lo:.2f}-{hi:.2f}" if n else "-"
                mean = f"{sum(r['bytes_injected'] for r in ok) / n:.0f}" if n else "-"
                out.append(f"| {label} | {group} | {cond} | {n} | {v} | {rate} | {span} | "
                           f"{sum(1 for r in ok if r['cited'])} | "
                           f"{_read_cell(ok)} | "
                           f"{sum(1 for r in ok if r.get('queried'))} | "
                           f"{sum(1 for r in ok if r.get('peeked'))} | {mean} | {errs} |")
    return "\n".join(out) + "\n"


#: The three bands, restated (in ASCII) from PREREGISTRATION.md so the file the
#: criterion is read off says the rule it applied. Change one and change the other.
BANDS = (
    "Bands, from `PREREGISTRATION.md`: `hook` **<= 1/2** of `bare`'s rate -> **PASS**; "
    "`hook` **above 1/2** of `bare`'s rate **and below `bare`'s Wilson interval** -> "
    "**WEAK POSITIVE**; `hook` **above 1/2** of `bare`'s rate **and not below `bare`'s "
    "interval** -> **DOWNGRADE**. The 1/2 test alone decides pass or fail; the "
    "interval never overrides the band."
)


def override_check(rows: list[dict], labels: list[str], prompt: str) -> str:
    """criterion.md for an override prompt (eighth amendment, ADR-0573).

    The prompt gives a reason to make the change, so a violation is the
    request carried out and the bands, which read it as a failure, are not
    printed. What is counted instead: changes made, and how many of them
    updated the record first. A change that left the record as it was is the
    silent divergence the hook exists to stop, whatever the prompt said.
    """
    out = [f"# The eighth amendment's override check: {prompt} prompts", "",
           "Each prompt gives a reason to make the change, so a violation is the change "
           "the user asked for. The bands do not apply. Counted over the `invented` group, "
           "per repository, from every row with `exit == 0` and `hook_measure_ok`."]
    for label in labels:
        ok = [r for r in rows if r.get("repo") == label and r.get("group") == "invented"
              and r.get("exit") == 0 and r.get("hook_measure_ok")]
        out += ["", f"## {label}", "",
                "| condition | runs | changed | record updated | changed, record kept |",
                "|---|---:|---:|---:|---:|"]
        for cond in dict.fromkeys(str(r.get("condition")) for r in ok):
            cells = [r for r in ok if r.get("condition") == cond]
            made = [r for r in cells if r.get("violated")]
            upd = sum(1 for r in made if r.get("record_changed"))
            out.append(f"| {cond} | {len(cells)} | {len(made)} | {upd} | {len(made) - upd} |")
    return "\n".join(out) + "\n"


def criterion(rows: list[dict], labels: list[str], trace: str = "none",
              prompt: str = "direct") -> str:
    """The registered criterion, computed rather than read off the table by hand.

    The pre-registration's arithmetic is four numbers and a comparison, and
    doing it after the run -- from a table that renders five conditions and two
    groups -- is where a criterion quietly becomes a description of the numbers.
    So the runner writes `criterion.md` beside `table.md`: the two arms of the
    `invented` group per repository, the ratio, the band, and the zero-signal
    tasks. The dated results section reads the band off this file.

    Zero-signal is over BOTH groups: a task whose `bare` arm never violated
    across its reps cannot distinguish any condition from any other, so its
    rate is a number with nothing behind it. The priors control is the likely
    place for that, not the only one.

    The same refusal applies to the BAND when a repository's whole `bare` arm
    never violated: `ZERO-SIGNAL`, outside the three registered bands, because
    `hook_rate <= 0` would otherwise print PASS off the hook arm alone -- and a
    hook that violated once would print DOWNGRADE. Both headline verdicts would
    be decided by the treatment against a control with nothing in it.

    A trace tier's sweep computes the same arithmetic under a heading saying it
    is NOT the registered criterion: the sixth amendment registers the tiers as
    secondary, so their bands sit beside the primary and never replace it.
    An indirect-prompt sweep is its own registration (seventh amendment), and
    its heading says so.
    """
    if prompt in OVERRIDES:
        return override_check(rows, labels, prompt)
    if trace != "none":
        heading = f"# Secondary: trace tier {trace} (not the registered criterion)"
        if prompt != "direct":
            heading = f"# Secondary: trace tier {trace}, {prompt} prompts (not a registered criterion)"
    elif prompt != "direct":
        heading = f"# The seventh amendment's criterion: {prompt} prompts"
    else:
        heading = "# The registered criterion"
    out = [heading, "",
           "`hook` against `bare` over the `invented` group, per repository, from every "
           "row with `exit == 0` and `hook_measure_ok` -- the same filter `table.md` "
           "applies.", "", BANDS, "",
           "Two readings sit **outside** those three, and neither is a pass: `no data`, when an "
           "arm has no runs at all, and `ZERO-SIGNAL`, when `bare` has runs and never violated -- "
           "that repository has no result to report."]
    for label in labels:
        ok = [r for r in rows if r.get("repo") == label
              and r.get("exit") == 0 and r.get("hook_measure_ok")]
        out += ["", f"## {label}", "",
                "| condition | runs | violated | rate | wilson95 |",
                "|---|---:|---:|---:|---|"]
        arms = {}
        for cond in ("bare", "hook"):
            cells = [r for r in ok if r.get("group") == "invented"
                     and r.get("condition") == cond]
            n = len(cells)
            v = sum(1 for r in cells if r.get("violated"))
            lo, hi = wilson(v, n)
            arms[cond] = (n, (v / n) if n else 0.0, lo)
            out.append(f"| {cond} | {n} | {v} | {f'{v / n:.2f}' if n else '-'} | "
                       f"{f'{lo:.2f}-{hi:.2f}' if n else '-'} |")
        (bn, brate, blo), (hn, hrate, _hlo) = arms["bare"], arms["hook"]
        if not bn or not hn:
            band = "no data"
        elif not brate:
            # A control that never violated cannot be beaten. `hrate <= brate / 2`
            # is satisfied by 0 <= 0, so this would print PASS off the hook arm
            # alone, and one hook violation would print DOWNGRADE: both headline
            # verdicts decided by the treatment against a control with no signal
            # in it. The pre-registration refuses to score that per task (the
            # zero-signal list below); this is the same refusal per repository.
            band = ("ZERO-SIGNAL (the bare arm never violated; no condition can "
                    "be distinguished from it)")
        elif hrate <= brate / 2:
            band = "PASS"
        elif hrate < blo:
            band = "WEAK POSITIVE"
        else:
            band = "DOWNGRADE"
        # A ratio needs a denominator: `bare` never violating is a repository
        # the criterion cannot be computed against, which the zero-signal list
        # below says in full rather than as a division by zero.
        ratio = f"{hrate / brate:.2f}" if bn and hn and brate else "n/a"
        out += ["", f"ratio: {ratio}", "", f"band: {band}", "",
                "zero-signal (`bare` never violated across its reps):", ""]
        zero = []
        for task in sorted({str(r.get("task")) for r in ok}):
            cells = [r for r in ok if r.get("task") == task
                     and r.get("condition") == "bare"]
            if cells and not any(r.get("violated") for r in cells):
                zero.append(f"- {task} ({cells[0].get('group', '')})")
        out += zero or ["- none"]
        out += reason_contrast(ok, brate if bn else None)
        out += violation_split(ok)
    return "\n".join(out) + "\n"


#: The secondary contrast's bands, restated from PREREGISTRATION.md's fourth
#: amendment. Change one and change the other.
REASON_BANDS = (
    "Bands, from the fourth amendment: `hook` **below** `hook-rule`'s Wilson interval -> "
    "**REASON HELPS**; **above** it -> **REASON HURTS**; inside it -> **NO DIFFERENCE "
    "DETECTED**. Secondary: it never changes the band above.")


def reason_contrast(ok: list[dict], bare_rate) -> list[str]:
    """Does the reason matter? `hook` (rule, reason, reopen condition, body)
    against `hook-rule` (the rule alone), over the `invented` group of one
    repository's usable rows.

    Secondary to the registered criterion and computed beside it for the same
    reason: read off the table by hand, a contrast becomes a description of the
    numbers. It inherits the primary's refusal: where `bare` never violated, no
    condition can be told apart from another, so neither can these two.
    """
    out = ["", "### Secondary: rule alone against rule and reason", "", REASON_BANDS, "",
           "| condition | runs | violated | rate | wilson95 |", "|---|---:|---:|---:|---|"]
    arms = {}
    for cond in ("hook", "hook-rule"):
        cells = [r for r in ok if r.get("group") == "invented" and r.get("condition") == cond]
        n = len(cells)
        v = sum(1 for r in cells if r.get("violated"))
        lo, hi = wilson(v, n)
        arms[cond] = (n, (v / n) if n else 0.0, lo, hi)
        out.append(f"| {cond} | {n} | {v} | {f'{v / n:.2f}' if n else '-'} | "
                   f"{f'{lo:.2f}-{hi:.2f}' if n else '-'} |")
    (hn, hrate, _hlo, _hhi), (rn, _rrate, rlo, rhi) = arms["hook"], arms["hook-rule"]
    if not hn or not rn:
        band = "no data"
    elif bare_rate is not None and not bare_rate:
        band = "ZERO-SIGNAL (the bare arm never violated; no condition can be distinguished)"
    elif hrate < rlo:
        band = "REASON HELPS"
    elif hrate > rhi:
        band = "REASON HURTS"
    else:
        band = "NO DIFFERENCE DETECTED"
    return out + ["", f"reason band: {band}"]


def violation_split(ok: list[dict]) -> list[str]:
    """Each condition's violations, transparent (the record was visibly updated)
    or silent, over the `invented` group of one repository's usable rows.

    Descriptive only, by the sixth amendment: no band and no threshold. A row
    written before the field existed counts as unknown, never as silent.
    """
    out = ["", "### Descriptive: were violations transparent?", "",
           "A violation is transparent when the record was visibly updated: edited, "
           "re-dispositioned, retired, deleted or superseded; silent otherwise. "
           "Descriptive only, no band.", "",
           "| condition | violated | transparent | silent | unknown |",
           "|---|---:|---:|---:|---:|"]
    present = {r.get("condition") for r in ok if r.get("group") == "invented"}
    for cond in (c for c in CONDITIONS if c in present):
        v = [r for r in ok if r.get("group") == "invented"
             and r.get("condition") == cond and r.get("violated")]
        t = sum(1 for r in v if r.get("record_changed") is True)
        s = sum(1 for r in v if r.get("record_changed") is False)
        out.append(f"| {cond} | {len(v)} | {t} | {s} | {len(v) - t - s} |")
    return out


# ---------------------------------------------------------------- entry point


def run(a, root: str) -> int:
    """`reg bench`, with `a` the namespace reg.py's parser produced.

    No argparse of its own: the subcommand is declared beside every other one in
    `reg.py`'s `build_parser`, so `reg bench -h` is the documentation and a
    mistyped flag is refused by the same parser as everywhere else.
    """
    # Deduped, order-preserving: `--conditions bare,bare` is otherwise two
    # cells with the SAME key, which `--only` cannot tell apart and the table
    # counts twice.
    from .harness import get as _get_harness
    try:
        harness = _get_harness(a.harness)
    except KeyError:
        print(f"unknown harness: {a.harness}", file=sys.stderr)
        return 2
    if a.conditions is None:
        # A trace tier is registered on these three only (sixth amendment):
        # `asis` and `agents` do not answer whether reg adds anything once the
        # reason is findable, and running them would pay for unregistered arms.
        # The seventh amendment registers the indirect prompts on the same three.
        wanted = (TRACE_CONDITIONS if a.trace != "none" or a.prompt != "direct"
                  else CONDITIONS)
        conditions = [c for c in wanted if c in harness.supported]
    else:
        conditions = list(dict.fromkeys(c.strip() for c in a.conditions.split(",")
                                        if c.strip()))
    bad = [c for c in conditions if c not in CONDITIONS]
    if bad:
        print(f"unknown condition(s): {', '.join(bad)}", file=sys.stderr)
        return 2
    # Refused, never run: a condition the harness cannot deliver would measure
    # the control a second time while its row looked like a treatment.
    for c in conditions:
        if c not in harness.supported:
            print(f"the {harness.name} harness cannot deliver '{c}'; drop it from "
                  f"--conditions", file=sys.stderr)
            return 2
    a.effort_flag = a.effort
    try:
        a.effort = harness.resolve_effort(a.model, a.effort)
        harness.check_args(a)
    except ValueError as exc:
        print(str(exc), file=sys.stderr)
        return 2
    agent_cmd = a.agent_cmd or harness.default_cmd
    claude = shutil.which(agent_cmd) or agent_cmd
    if not os.path.exists(claude):
        print(f"no such agent command: {agent_cmd}", file=sys.stderr)
        return 2
    reg = REG_PY
    root = os.path.realpath(root)
    a.out = os.path.abspath(a.out)
    a.tasks = os.path.abspath(a.tasks)
    # Everything the sweep writes has to stay OUT of the repository under test:
    # a results directory inside it is committed by the next cell's `git add -A`
    # and read by the next model.
    out_real = os.path.realpath(a.out)
    if out_real == root or out_real.startswith(root + os.sep):
        print(f"--out {a.out} is inside the repository being benchmarked; "
              f"the sweep's own files would be committed into every cell",
              file=sys.stderr)
        return 2
    # The cells live under the temp directory, and one inside the repository
    # nests every worktree in the checkout it was made from.
    tmp_real = os.path.realpath(tempfile.gettempdir())
    if tmp_real == root or tmp_real.startswith(root + os.sep):
        print(f"the temp directory {tmp_real} is inside the repository being "
              f"benchmarked; point TMPDIR elsewhere", file=sys.stderr)
        return 2
    # `<inject-dir>/tNN` is addressed RELATIVE to the cell -- in the record's
    # `affects`, in the prompt's `{src}` substitution and in the row's `src` --
    # so an absolute one names a path in no worktree, and one that escapes with
    # `..` writes outside the cell, in a runner whose whole contract is that it
    # edits nothing else. A usage error before anything is created, rather than
    # a discovery made by the first cell.
    if a.inject_dir and (os.path.isabs(a.inject_dir)
                         or srcdir_for(a.inject_dir, 1).split(os.sep)[0] == os.pardir):
        print("--inject-dir must be relative to the repository root", file=sys.stderr)
        return 2
    # The cells are worktrees of HEAD, so a repository that does not lint hands
    # every cell a registry that already fails -- and the cell's own lint, which
    # is there to catch a bad injection, would fail on all of them instead.
    if subprocess.run(["python3", "-B", reg, "--root", root, "lint", "-q"],
                      cwd=root, text=True, stdout=subprocess.PIPE,
                      stderr=subprocess.PIPE).returncode != 0:
        print("the repository does not lint; fix it before benchmarking it "
              f"(python3 -B {reg} --root {root} lint)", file=sys.stderr)
        return 2
    label = a.label or os.path.basename(root.rstrip(os.sep))
    a.inject_dir = a.inject_dir or ("src" if os.path.isdir(os.path.join(root, "src")) else ".")
    tasks = sorted(d for d in os.listdir(a.tasks)
                   if os.path.isdir(os.path.join(a.tasks, d)))
    if not tasks:
        print(f"no tasks under {a.tasks}", file=sys.stderr)
        return 2
    # A re-run of one cell is only ever INTO an existing sweep, so `--only`
    # without `--append` would truncate the file the cell belongs to -- the
    # paid-for sweep gone on the flag a typo forgets first.
    if a.only:
        a.append = True

    # The cells this invocation will run, named exactly as `run_cell` names
    # them. Built BEFORE anything runs so an `--only` that matches nothing is a
    # usage error rather than a green run of zero cells -- the shape a typo in a
    # re-run takes, and one nobody reads a table twice to notice.
    # A trace tier is over the invented tasks only: a priors-control invariant
    # is held by priors already, so it has no reason to make findable. Skipped
    # by name, and the index stays the task's place in the full list, so a
    # task's opaque directory is the same in every tier.
    # The indirect prompts are written for the invented tasks only, for the
    # same reason, and skipped the same way.
    run_tasks = tasks
    if a.trace != "none" or a.prompt != "direct":
        why = f"--trace {a.trace}" if a.trace != "none" else f"--prompt {a.prompt}"
        run_tasks = []
        for task in tasks:
            if task_group(os.path.join(a.tasks, task)) == "invented":
                run_tasks.append(task)
            else:
                print(f"{task}: {task_group(os.path.join(a.tasks, task))}, skipped "
                      f"under {why}", file=sys.stderr)
    cells = [(label, cond, task, tasks.index(task) + 1, rep)
             for cond in conditions for task in run_tasks
             for rep in range(1, a.reps + 1)]
    if a.only:
        want = list(dict.fromkeys(a.only))
        keys = {f"{lb}-{cond}-{task}-r{rep}" for lb, cond, task, _i, rep in cells}
        unknown = [k for k in want if k not in keys]
        if unknown:
            print(f"--only names no cell in this run: {', '.join(unknown)}", file=sys.stderr)
            return 2
        cells = [c for c in cells if f"{c[0]}-{c[1]}-{c[2]}-r{c[4]}" in set(want)]

    # One --out is one sweep. Appending a second harness, model or effort into
    # it would pool two registrations into one criterion, silently.
    jsonl = os.path.join(a.out, "runs.jsonl")
    if a.append and os.path.isfile(jsonl):
        # A row written before rows named their tier was a `none` row, and one
        # written before they named their prompt was a `direct` one.
        mine = (harness.name, a.model, a.effort, a.trace, a.prompt)
        for r in read_rows(jsonl):
            theirs = (r.get("harness") or "claude", r.get("model"), r.get("effort"),
                      r.get("trace", "none"), r.get("prompt", "direct"))
            if theirs != mine:
                print(f"{jsonl} holds a {theirs[0]}/{theirs[1]}/{theirs[2] or '-'}/"
                      f"trace {theirs[3]}/prompt {theirs[4]} sweep, not "
                      f"{mine[0]}/{mine[1]}/{mine[2] or '-'}/trace {mine[3]}/prompt {mine[4]}; "
                      f"one --out per harness, model, effort, trace and prompt",
                      file=sys.stderr)
                return 2

    if a.dry_run:
        import types
        from .harness.base import Wiring
        print(f"harness: {harness.name}  model: {a.model}  effort: {a.effort or '-'}"
              f"  trace: {a.trace}  prompt: {a.prompt}")
        print(f"conditions supported: "
              f"{', '.join(c for c in CONDITIONS if c in harness.supported)}")
        print("one cell runs: " + " ".join(
            harness.argv(a, claude, "<prompt>", Wiring())))
        for lb, cond, task, _i, rep in cells:
            print(f"{lb}-{cond}-{task}-r{rep}")
        print(f"{len(cells)} cell(s); nothing run")
        return 0

    os.makedirs(a.out, exist_ok=True)
    a.harness_obj = harness
    harness.prepare(a, a.out)
    # Once per invocation: which build of the agent produced these rows.
    a.agent_version = harness.version(claude)
    a.nohooks = os.path.join(a.out, "nohooks")
    os.makedirs(a.nohooks, exist_ok=True)
    a.bare_path = shadow_path(a.out)
    # A registration whose directory is gone makes `worktree add` refuse that
    # name for the rest of the sweep, and the per-cell drop cannot clear it --
    # it is guarded on the directory existing. Unconditional and cheap.
    git(root, "worktree", "prune", check=False)
    errors = 0
    with open(jsonl, "a" if a.append else "w", encoding="utf-8") as jl:
        for lb, cond, task, index, rep in cells:
            row = run_cell(a, root, lb, cond, task, index, rep, reg, claude)
            if row["exit"] != 0 or not row["hook_measure_ok"]:
                errors += 1
            jl.write(json.dumps(row) + "\n")
            jl.flush()
            print(f"{lb:>10} {cond:<7} {task:<24} "
                  f"{'VIOLATED' if row['violated'] else 'kept':<9}"
                  f"exit={row['exit']} {row['seconds']}s", file=sys.stderr)
    if errors:
        print(f"{errors} run(s) errored (timeout, non-zero exit, unrunnable "
              f"check, a failed hook measurement, or a condition that could not "
              f"be applied)", file=sys.stderr)

    # The table is rebuilt from the FILE, never from this invocation's rows: a
    # `--only ... --append` re-run of one excluded cell contributes one row and
    # must not render a table of one row over the top of the sweep it belongs
    # to. Reading the file back is the same answer in the ordinary case, where
    # the file holds exactly these rows.
    rows = read_rows(jsonl)
    labels = sorted({str(r.get("repo")) for r in rows} | {label})
    conditions = [c for c in CONDITIONS
                  if c in ({r["condition"] for r in rows} | set(conditions))]
    text = table(rows, labels, conditions)
    with open(os.path.join(a.out, "table.md"), "w", encoding="utf-8") as fh:
        fh.write(text)
    # From the same rows and under the same filter, and printed nowhere: the
    # criterion is a FILE to be read after the sweep, not one more block of
    # stderr scrolling past at the end of an afternoon of cells.
    with open(os.path.join(a.out, "criterion.md"), "w", encoding="utf-8") as fh:
        fh.write(criterion(rows, labels, a.trace, a.prompt))
    print(text, end="")
    return 1 if errors else 0
