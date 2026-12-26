#!/usr/bin/env python3
"""reg -- a per-repo registry of design decisions, fallbacks and assumptions.

Records the things that are expensive to recover and easy to throw away: where
the code degrades SILENTLY, what it assumes, what was decided and why, what is
knowingly incomplete, and what a magic constant means. Each record is one fact,
in one file, anchored to the code it governs, so it can be surfaced at the moment
someone edits that code instead of sitting in a document nobody can load.

Dependency-free by contract: this runs from a Claude hook, from pre-commit and
from cron, where the interpreter is a bare ``python3``. Standard library only --
no PyYAML, no TOML floor, no pip step in any consuming project. Records are plain
Markdown with a small frontmatter header, fully readable and writable WITHOUT
this tool; it is an accelerator for query and lint, never a gate on access.
The one exception is opt-in: ``reg mcp`` imports the MCP SDK, which the
``chesterton[mcp]`` extra installs, and nothing else imports it (ADR-0527).

  reg init                       set up .reg/config and the record directory
  reg new --kind ... --title ... allocate the next number and scaffold a record
  reg query --file PATH          every record anchored to that path, ALL kinds
  reg query --open               records still needing a human decision
  reg show ID                    one record, whole
  reg verify [ids|--all]         run the records' checks; opt-in per repository
  reg lint [--self-test]         structural checks; --self-test proves they fail
  reg hook                       hook entry point; silent when nothing matches

Exit codes: 0 clean, 1 findings or failure, 2 usage, 3 no repository found.
"""
from __future__ import annotations

import argparse
import datetime
import os
import re
import sys

#: Release identity, reported by `reg --version` and matched by the `v<X>`
#: git tag a consumer pins in .pre-commit-hooks.yaml. It is NOT a staleness
#: signal and nothing compares it: a hand-maintained number that drifts is a
#: wrong staleness signal, and a wrong one is worse than none. Every change
#: ships as its own release (ADR-0489): bump the patch level with it and tag
#: the commit; tests/test_reg_version_refs.sh keeps the docs' tags in step.
__version__ = "0.30.0"

#: This file's own directory: reg's root, holding reglib/, hooks/ and bench/.
_HERE = os.path.dirname(os.path.realpath(__file__))
# reg's root, not reglib/ itself: the package is imported AS a package,
# so `reglib` is the one top-level name reg adds to sys.path (a flat `frontmatter`
# module once shadowed python-frontmatter).
if _HERE not in sys.path:
    sys.path.insert(0, _HERE)

from reglib import anchors          # noqa: E402
from reglib import atomic           # noqa: E402
from reglib import budget as budget_mod  # noqa: E402
from reglib import doctor as doctor_mod  # noqa: E402
from reglib import frontmatter      # noqa: E402
from reglib import hook_agy as hook_agy_mod  # noqa: E402
from reglib import langset as langset_mod  # noqa: E402
from reglib import lint as lint_mod  # noqa: E402
from reglib import record as record_mod  # noqa: E402
from reglib import render as render_mod  # noqa: E402
from reglib import renumber as renumber_mod  # noqa: E402
from reglib import shipped  # noqa: E402
from reglib import store as store_mod    # noqa: E402
from reglib import tombstones as tombstones_mod  # noqa: E402
from reglib.record import KINDS, Record  # noqa: E402

EXIT_OK, EXIT_FINDINGS, EXIT_USAGE, EXIT_NOREPO = 0, 1, 2, 3


def _tools():
    """The tool subsystem, imported on first use rather than at startup (ADR-0270).

    Not wrapped in try/except: a caller that asked for `reg tool` must see the
    ImportError, never "this repo declares no tools". Callers reachable without
    a manifest guard on it first, and never get here. `self_import_check()`
    imports every reglib module, so a lazy accessor needs no entry there.
    """
    from reglib import tools as tools_mod
    return tools_mod


def _verify():
    """The check runner, imported on FIRST USE -- and this one is a boundary,
    not just a cost.

    `reglib/verify.py` is the only module here that EXECUTES repository-supplied
    text: a record's `check` is a shell command, run with the caller's
    environment. Lint, the two pre-commit hooks and the retrieval hook must
    never be able to reach it, and an import at the top of this file would put
    it one attribute lookup away from all four -- so the guarantee is stated as
    an import, where it can be pinned (`tests/test_reg_verify.sh`), rather than
    as a convention in a docstring.

    Same shape as `_tools` and deliberately NOT wrapped in try/except: a caller
    who asked for `reg verify` must see the ImportError.
    """
    from reglib import verify as verify_mod
    return verify_mod


def _bench():
    """Lazy, like `_tools`: `reg bench` is the one command that drives a model,
    and neither the hook nor lint should import a module that knows how."""
    from reglib import bench as bench_mod
    return bench_mod


def self_import_check() -> None:
    """Import every module reg ships or names. Raises the first ImportError.

    An install pre-flight: `import reg` alone is not proof that the install is
    complete, because some modules are imported inside the command that needs
    them -- `tools`, `importer`, `compact` -- so an install missing any of them
    imports cleanly and dies the first time somebody runs `reg tool`,
    `reg import` or `reg compact`. tests/test_reg_package.sh calls it.

    Two passes, because the two failures they catch are different and neither
    pass sees the other's:

    * `pkgutil.iter_modules` over reglib/ imports every module that IS there, which
      catches one that shipped broken -- a syntax error, a stdlib name that
      moved -- even where nothing else imports it.
    * an `ast` walk of reg.py and reglib/*.py collects every module name the
      CLI's own source imports, at any nesting depth, and imports those too.
      This is the half that catches an ABSENT file: a directory listing cannot
      miss what is not in it, so the only evidence that reglib/tools.py should
      exist is the `from reglib import tools` sitting inside `_tools()`. Every
      stdlib name comes along for the ride and costs an import that has
      already happened.

    Structural on purpose, rather than a list of accessors to call: a list
    extended by hand on the day each lazy import is written is a list that
    misses one.

    Deliberately NOT wrapped in try/except -- the caller is an install gate and
    wants the ImportError, naming the module, on stderr.
    """
    import ast
    import importlib
    import pkgutil

    here = os.path.dirname(os.path.realpath(__file__))
    lib = os.path.join(here, "reglib")
    wanted = ["reglib." + m.name for m in pkgutil.iter_modules([lib])]
    seen = set(wanted)
    sources = [os.path.realpath(__file__)]
    sources += [os.path.join(lib, f) for f in sorted(os.listdir(lib)) if f.endswith(".py")]
    for path in sources:
        with open(path, "r", encoding="utf-8") as fh:
            tree = ast.parse(fh.read(), path)
        for node in ast.walk(tree):
            if isinstance(node, ast.Import):
                names = [alias.name.split(".")[0] for alias in node.names]
            elif isinstance(node, ast.ImportFrom):
                # Relative imports exist only inside reglib/, one level deep,
                # so `.` is the package. `from <pkg> import x` may name a
                # MODULE x -- that is how every sibling is reached -- so each
                # alias is a candidate; `from <pkg>.mod import X` names mod.
                base = "reglib" if node.level else ""
                if node.module:
                    base = f"{base}.{node.module}" if base else node.module
                if base == "reglib":
                    names = [f"reglib.{alias.name}" for alias in node.names]
                elif base.startswith("reglib."):
                    names = [base]
                else:
                    names = [base.split(".")[0]] if base else []
            else:
                continue
            for name in names:
                if name != "__future__" and name not in seen:
                    seen.add(name)
                    wanted.append(name)
    # The one optional dependency (ADR-0527): the SDK and the module that needs
    # it are imported when the extra is installed, which still catches a broken
    # mcp_server, and skipped when it is not, which is a complete install.
    import importlib.util
    if importlib.util.find_spec("mcp") is None:
        wanted = [n for n in wanted
                  if n not in _MCP_EXTRA_MODULES and n.split(".")[0] not in _MCP_EXTRA_DEPS]
    for name in sorted(wanted):
        importlib.import_module(name)


#: What the `mcp` extra brings, and the one reglib module that imports it.
_MCP_EXTRA_DEPS = frozenset({"mcp", "mcp_types", "anyio"})
_MCP_EXTRA_MODULES = frozenset({"reglib.mcp_server"})


def _tools_live(root: str) -> bool:
    """Whether the tool subsystem is live for `root`: manifest, and not `off`.

    `store.tools_enabled` (ADR-0270), for a caller that holds a root but no Store.
    """
    return store_mod.tools_enabled(store_mod.Config.load(root), root)


# The refusal `reg tool` gives under `tools: off`: applied once, in `main`, to
# every subcommand under the `tool` parser, with EXIT_USAGE (ADR-0469).
_TOOLS_OFF_MESSAGE = (
    "tools are off in .reg/config (tools: off); remove the key to use reg tool")


def _die(message: str, code: int = EXIT_FINDINGS) -> "int":
    print(f"reg: {message}", file=sys.stderr)
    return code


def _silence_stdout() -> None:
    """Point fd 1 at devnull so the interpreter's shutdown flush cannot fail.

    Catching `BrokenPipeError` in `main` is not enough on its own. CPython
    flushes `sys.stdout` again as it tears the interpreter down, AFTER `main`
    has returned, and an EPIPE there is reported as exit status 120 with an
    `Exception ignored in: <_io.TextIOWrapper ...>` traceback that no handler
    can reach. Replacing the file descriptor gives that flush somewhere
    harmless to go.

    Best-effort: if the dup2 itself fails there is nothing further to try, and
    the status this exists to protect is already the less important half of a
    run whose reader has gone away.

    `ValueError` is caught beside `OSError` because `sys.stdout.fileno()` raises
    it -- "I/O operation on closed file" -- before `dup2` is ever reached, on a
    `sys.stdout` that something has closed. Not reachable through the CLI today,
    but this is the common tail of EVERY exception exit in `main`, so a raise
    from here converts an already-decided `code` into an uncaught traceback:
    exactly the failure class the function exists to remove.
    """
    try:
        devnull = os.open(os.devnull, os.O_WRONLY)
        os.dup2(devnull, sys.stdout.fileno())
        os.close(devnull)
    except (OSError, ValueError):
        pass


def _refuse_root(where: str | None) -> int:
    """The one refusal for a root that could not be resolved.

    One copy, because the message is the point. An explicit ``--root`` is
    authoritative (``store.resolve_root``), so a caller that names a tree which
    is not a repository gets told WHICH tree and that the upward search is still
    available by omitting the flag. Eight ``tool`` subcommands carried their own
    inline copy of this and printed "no repository here" for a path the user had
    just typed -- naming neither the path nor the flag that caused it, which is
    exactly the wrong answer the authoritative-root rule exists to prevent.

    Called from ``main`` alone: the resolution happens once, before any command
    runs, so a command body can no longer answer this question differently.
    """
    # An empty --root is a malformed invocation, not a missing repository, and
    # it says so with EXIT_USAGE. Reporting it as "no repository here" would
    # send the caller looking for a checkout when the real fault is an unset
    # variable in whatever built the command line.
    if where is not None and not where.strip():
        return _die(
            "--root was given an empty path; pass a directory, or omit "
            "--root to search upward from cwd", EXIT_USAGE)
    return _die(
        (f"no repository at {where!r} (no .reg/config and no .git); "
         "run 'reg init' there, or omit --root to search upward from cwd"
         if where else
         "no repository here (no .reg/config and no .git); "
         "run 'reg init' at the repo root"), EXIT_NOREPO)


def _resolve_root_for_init(explicit: str | None) -> str | None:
    """``init``'s root: the directory it will turn into a registry.

    The one command that must NOT require a repository, because making one is
    its job -- so it cannot go through ``store.resolve_root``, which refuses a
    plain directory. It still refuses the two cases that are caller bugs rather
    than intentions: an EMPTY ``--root`` (the unset-variable shape that ran
    ``init`` against whatever repository the cwd sat in), and a path that does
    not exist. ``init`` deliberately does not ``mkdir`` its own root: a typo
    would otherwise materialise a registry nobody asked for, in a directory
    nobody will look in again.
    """
    if explicit is None:
        return anchors.canonical(os.getcwd())
    if not explicit.strip():
        return None
    root = anchors.canonical(explicit)
    return root if os.path.isdir(root) else None


def _open_store(args):
    """The store for the already-resolved root. ``main`` guarantees ``args.root``."""
    return store_mod.Store(args.root).load()


def _rewrites_records(cmd, writes=lambda args: True):
    """`cmd`, run under `store.allocation_lock` whenever it will rewrite records.

    A rewrite loads a record, edits it and replaces the file, so two at once
    each replace the other's edit: measured 2026-11-10, a concurrent
    `reg set --owner` and `reg set --append-body` on one record lost one of the
    two in 10 of 12 rounds, the appended prose included. The lock `new`,
    `import` and `renumber` take excludes these from each other and from an
    allocation that rewrites the same record (`new --supersedes`). It is taken
    before the store loads, for the reason `allocation_lock` gives, and never
    nests: none of these commands reaches a locked one.
    """
    def run(args):
        if not writes(args):
            return cmd(args)
        with store_mod.allocation_lock(args.root):
            return cmd(args)
    run.__name__, run.__doc__ = cmd.__name__, cmd.__doc__
    return run


# ---------------------------------------------------------------------------
# init
# ---------------------------------------------------------------------------

# A README in each record directory, because the numbering looks wrong before it
# is explained. The counter is repo-wide, so any ONE prefix is gappy -- `ASMP-0004`
# with no ASMP-0001 reads as "0001 through 0003 are free" to a human doing `ls`,
# and to an agent hand-writing a file. Collisions are caught (`duplicate-id`), but
# a jump-ahead is not, so the explanation has to reach the moment of the mistake.
# `Store.load` skips README.md by name, so this is inert to every other command.
_README_TMPL = """\
# Records

One fact per file, named `PREFIX-NNNN-slug.md`. **The number is the identity**;
the prefix is a rendered affordance of `kind`.

{holds}

## The counter is repo-wide

It is shared by every record directory, so `ASMP-0004` means nothing else anywhere
is 0004. That is what makes a bare `@reg 0004` marker in code unambiguous, and what
lets a record change kind -- the file renames, the number never moves, and markers
already in the tree keep resolving.

So any one prefix looks gappy, and that is correct: `ASMP-0004` beside `ASMP-0011`
does not mean 0005-0010 are free. They are in another record directory, or they were
deleted. **Numbers are never reused** -- reusing one would silently repoint every
marker and prose reference that named it.

## Never pick an ID by hand

Run `reg new`; it allocates the next number. A hand-picked number that collides is a
`reg lint` error, but one that merely skips ahead is accepted and widens the gap
permanently.

`reg query` with no arguments lists every record in number order across all
directories -- the view where the sequence is legible. `ls` shows one slice of it.
"""


def _write_readme(root: str, rel_dir: str, holds: str) -> None:
    path = os.path.join(root, rel_dir, "README.md")
    if os.path.exists(path):
        return
    atomic.atomic_write_text(path, _README_TMPL.format(holds=holds))


_PRECOMMIT_PATH = ".pre-commit-config.yaml"


#: Where the published hooks live. `.pre-commit-hooks.yaml` sits at the root
#: of this repository, and `v*` tags are cut on it (CHANGELOG.md).
_UPSTREAM_REPO = "https://github.com/telharrar/chesterton"

#: The ids `.pre-commit-hooks.yaml` offers, in the order a consumer must list
#: them: the fixer ahead of the gate that would otherwise report what the fixer
#: repairs (ADR-0352). tests/test_reg_records.sh checks each against the manifest.
_PRECOMMIT_HOOK_IDS = ("reg-render", "reg-lint", "reg-scan")

#: Every stage the hooks above declare. Written as `default_install_hook_types`
#: so a bare `pre-commit install` installs all three -- the per-stage
#: `--hook-type` form is how a clone ends up with no `pre-merge-commit` stage,
#: and a merge commit skips `pre-commit` entirely.
_PRECOMMIT_STAGES = "[pre-commit, pre-merge-commit, pre-push]"


def _precommit_snippet() -> str:
    """A pre-commit config running the PUBLISHED hooks, pinned to this release.

    The file is committed, so it has to work in every clone and in CI. It used
    to be a `repo: local` naming this installation's hook scripts by absolute
    path -- correct on the machine that ran `reg init` and nowhere else. The
    rev is the running reg's own release tag: the one rev this tool can vouch
    for without a placeholder, since every `__version__` is cut as that tag
    (ADR-0489). `reg-render` is listed even where `render_targets` is unset; it is
    silent there, and listing it now means setting the key later needs no
    second edit to this file.
    """
    hooks = "".join(f"      - id: {h}\n" for h in _PRECOMMIT_HOOK_IDS)
    return (
        "# Decision-registry gates, pinned to the reg release that wrote this file.\n"
        "# reg-render regenerates stale rules files (silent without render_targets);\n"
        "# reg-lint BLOCKS on structural faults; reg-scan only counts, never blocks.\n"
        f"default_install_hook_types: {_PRECOMMIT_STAGES}\n"
        "repos:\n"
        f"  - repo: {_UPSTREAM_REPO}\n"
        f"    rev: v{__version__}\n"
        "    hooks:\n"
        f"{hooks}"
    )


def _init_wire_precommit(root: str) -> None:
    """Write `.pre-commit-config.yaml`, or print it when one already exists.

    It NEVER edits a config that is already there. Merging YAML would mean
    parsing it, and this tool is stdlib-only: no yaml module, so any merge would
    be a regex over somebody else's hand-commented file. Printing the block and
    letting the reader paste it is the honest version of the same offer.
    """
    snippet = _precommit_snippet()
    pc_path = os.path.join(root, _PRECOMMIT_PATH)
    if os.path.exists(pc_path):
        print(f"\n{pc_path} exists; not modified. Add these hooks to it -- and put "
              f"default_install_hook_types at its top level, or install every stage "
              f"with --hook-type:\n")
        print(snippet)
    else:
        atomic.atomic_write_text(pc_path, snippet)
        print(f"\nwrote {_PRECOMMIT_PATH}; run: pre-commit install")


def _kinds_epilog() -> str:
    """Every kind and its dispositions, for `reg new -h` -- rendered from KINDS,
    never typed, for the reason `cmd_init`'s README lines are (TODO-0442)."""
    lines = ["kinds, and the dispositions each accepts:"]
    for k in KINDS.values():
        lines.append(f"  {k.name} ({k.prefix}): {', '.join(k.disposition_names)}")
    return "\n".join(lines)


def _detect_langset(root: str) -> tuple[str, dict]:
    """The shipped langset naming the most files by extension, and the counts.

    `langset:` decides only a file with no extension and no shebang, so the
    question is what such a file in THIS tree most likely is -- and the tree's
    dominant language is the best evidence there is. `python` when nothing
    counts, which is what the default always was (TODO-0442).
    """
    counts: dict[str, int] = {}
    for rel in anchors.iter_repo_files(root, for_scan=False):
        name = langset_mod.EXT_LANGSET.get(os.path.splitext(rel)[1].lower())
        if name:
            counts[name] = counts.get(name, 0) + 1
    if not counts:
        return "python", counts
    return max(sorted(counts), key=lambda n: counts[n]), counts


def cmd_init(args) -> int:
    root = args.root
    langset, counts = ((args.langset, None) if args.langset is not None
                       else _detect_langset(root))
    cfg = store_mod.Config({
        "record_dirs": [args.record_dir],
        "adr_dir": args.adr_dir,
        "langset": langset,
    })
    cfg_path = os.path.join(root, store_mod.CONFIG_PATH)
    if os.path.exists(cfg_path) and not args.force:
        # `--pre-commit` is not a clobber, so it does not hit the clobber guard.
        # Wiring the gate into a registry that ALREADY exists is the common
        # case -- the flag was added for repositories that ran `reg init` before
        # it existed -- and the only way through here would otherwise be
        # `--force`, which rewrites `.reg/config` back to the defaults and
        # discards whatever the repository had configured. That is a destructive
        # answer to "install the hooks".
        if getattr(args, "pre_commit", False):
            print(f"{store_mod.CONFIG_PATH} already exists; left as it is.")
            _init_wire_precommit(root)
            return EXIT_OK
        return _die(f"{store_mod.CONFIG_PATH} already exists (use --force to overwrite)")
    # Rendered BEFORE anything reaches disk, and that ordering is the whole
    # point -- it is now structural, because `atomic_write_text` takes finished
    # text and no renderer can be handed to it. The history is why it exists:
    # `cfg.dump()` is round-trip checked and RAISES on a config its own parser
    # would refuse; called from inside `open(..., "w")` the truncation had
    # already happened by then, leaving `.reg/config` as a single comment line.
    # That failure is silent in the worst way -- the repo still looks
    # initialised, every setting reverts to its default, and `reg lint` reports
    # `0 record(s), no findings` at exit 0 while the records sit on disk. See
    # `reglib/atomic.py`.
    body = (
        "# reg configuration. Same small YAML subset as a record header.\n"
        + cfg.dump() + "\n"
        + "# Additional exact directory names omitted from every tree inspection.\n"
        + "# Built-in exclusions such as .git, .venv and node_modules remain active.\n"
        + "# skip_dirs:\n"
        + "#   - vendor\n"
        # Commented, not written: every one of these has a working default, and
        # a config that RESTATES a default is a second copy of it that goes
        # stale the day the default moves. They are here so the keys are
        # discoverable in the file the reader already has open -- which is the
        # gap this closes; `hook_field_cap` and `hook_min_per_file` shipped
        # documented nowhere at all.
        + "# One area of work per record (`reg new --area`), from this list; lint warns\n"
        + "# about an open record without one.\n"
        + "# areas:\n"
        + "#   - product\n"
        + "#   - licensing\n"
        + "# Retrieval budgets -- the HOOK only. `reg query --file` is the explicit\n"
        + "# read and always shows every record, whole. See the decision-registry\n"
        + "# skill's SCHEMA.md.\n"
        + "# hook_field_cap: 240          # chars of any one prose field before clipping\n"
        + "# hook_min_per_file: 1         # round-robin rounds guaranteed past hook_budget\n"
        + "# hook_hide_dispositions:      # retired: named in the tail, never detailed\n"
        + "#   - superseded\n"
        + "#   - eliminated\n"
        + "#   - done\n"
        + "#   - wontfix\n"
        + "# hook_max_paths: 8   # UserPromptSubmit paths looked up; the tail names the rest\n"
        + "# allocate_from: refs   # refs (fetch + every branch) | local"
        + "  # env REG_ALLOCATE_FROM overrides\n"
        + "# tools: auto   # auto (on when .reg/tools exists) | off\n"
        + "# verify: enabled   # let `reg verify` RUN a record's check; default disabled\n"
        + "# render_targets:   # claude | cursor | copilot | agents | a render_define name\n"
        + "#   - cursor\n"
        + "# render_define:    # \"<name>=<style>:<path>\", style claude|cursor|copilot|index\n"
        + "#   - \"cline=claude:.clinerules/reg-{id}.md\"\n"
        + "# langset_ext:      # \".<ext>=<langset>\", rules in .reg/langsets/<langset>.conf\n"
        + "#   - \".rb=ruby\"\n"
        + "# langset_comment:  # \"<langset>=<opener>\", repeatable\n"
        + "#   - \"ruby=#\"\n"
        + "# langset_file:     # \"<basename glob>=<langset>\", for files with no extension\n"
        + "#   - \"Dockerfile=shell\"\n"
        + "# langset_shebang:  # \"<interpreter>=<langset>\", checked before the shipped table\n"
        + "#   - \"ruby=ruby\"\n"
    )
    os.makedirs(os.path.dirname(cfg_path), exist_ok=True)
    atomic.atomic_write_text(cfg_path, body)
    # Both lines are RENDERED from the kind table, never typed. The typed
    # version listed `FMT`, a kind that was removed with the per-filetype
    # contract subsystem (ADR-0150) -- so every registry initialised after that
    # got a README naming a prefix `reg new` refuses, and this repo's own
    # docs/registry/README.md said so for a fortnight. A list of the kinds is
    # the one thing in that file that cannot be written down once.
    adr_prefix = KINDS["decision"].prefix
    adr_holds = (f"Holds `kind: decision` records (`{adr_prefix}`), "
                 f"the cross-industry convention.")
    other_holds = ("Holds every kind except `decision`: "
                   + ", ".join(f"`{k.prefix}`" for k in KINDS.values()
                               if k.name != "decision")
                   + ".")
    for d in cfg.all_dirs:
        os.makedirs(os.path.join(root, d), exist_ok=True)
        _write_readme(root, d, adr_holds if d == cfg.adr_dir else other_holds)
    print(f"initialised {store_mod.CONFIG_PATH}")
    for d in cfg.all_dirs:
        print(f"  records: {d}/")
    if counts is not None:
        seen = ", ".join(f"{n} {k}" for k, n in sorted(counts.items(), key=lambda kv: -kv[1]))
        print(f"  langset: {langset} ({'files by extension: ' + seen if seen else 'no source files found'}"
              f"; it decides only files with no extension and no shebang -- --langset overrides)")
    print("\nNext: reg new --kind fallback --title '...' --affects 'src/*.py'")
    if getattr(args, "pre_commit", False):
        _init_wire_precommit(root)
    else:
        # No path to the README: it is in the repository reg SHIPS from, not in
        # the one being initialised, so the pointer named a file an adopter
        # does not have (TODO-0438). The flag's own help is where they are.
        print("Wire the gate: reg init --pre-commit   (reg init -h describes it)")
    return EXIT_OK


# ---------------------------------------------------------------------------
# new
# ---------------------------------------------------------------------------

def cmd_new(args) -> int:
    # The lock wraps the STORE LOAD as well as the write -- see
    # store.allocation_lock for why locking around `next_number` alone would
    # still collide.
    with store_mod.allocation_lock(args.root):
        return _cmd_new_locked(args)


def _cmd_new_locked(args) -> int:
    st = _open_store(args)
    # A config note is a fact about `.reg/config` (or about the
    # `REG_ALLOCATE_FROM` override of it) that `Config` read, could not use and
    # ignored rather than raising over. `reg new` is where an unusable
    # allocation policy actually costs something, so the reader is told here
    # too, on stderr and without touching the exit code -- exactly as `reg scan`
    # reports the same notes.
    for note in st.config.notes:
        print(f"reg new: {note}", file=sys.stderr)

    kind = KINDS.get(args.kind)
    if kind is None:
        return _die(f"unknown kind {args.kind!r}; expected one of {', '.join(sorted(KINDS))}",
                    EXIT_USAGE)

    disposition = args.disposition
    if disposition is None:
        # No default, ever. The absence of a default is the mechanism.
        return _die(
            "--disposition is required and has no default; for kind "
            f"{kind.name!r} choose one of: "
            + ", ".join(f"{d.name} ({d.blurb})" for d in kind.dispositions),
            EXIT_USAGE)

    disp = kind.disposition(disposition)
    if disp is None:
        return _die(f"disposition {disposition!r} is not valid for kind {kind.name!r}; "
                    f"expected one of {', '.join(kind.disposition_names)}", EXIT_USAGE)

    # A number may not be allocated while any record is unreadable. The counter
    # is derived by scanning, so a file this tool cannot parse is a file whose
    # number it cannot see -- and the next id handed out is then one another
    # record already holds, in a repo where nothing can say so. There is no
    # --force: the collision is the thing being prevented, and an override would
    # be reached at exactly the moment it must not be.
    if st.errors:
        lines = "\n".join(f"  {err.path}: {err.message}" for err in st.errors)
        return _die(
            "refusing to allocate a number while records cannot be read:\n"
            f"{lines}\n"
            "fix them first: a number allocated while a record is unreadable "
            "can collide with it")
    # The same refusal for a retired number: a tombstone line that cannot be
    # read is a number the counter cannot see.
    if st.tombstone_errors:
        lines = "\n".join(f"  {tombstones_mod.TOMBSTONES_PATH}"
                          + (f" line {n}" if n else "") + f": {msg}"
                          for n, msg in st.tombstone_errors)
        return _die(
            "refusing to allocate a number while tombstones cannot be read:\n"
            f"{lines}\n"
            "fix them first: a retired number the counter cannot see can be reissued")

    # Refs by default: a clone that allocates off its own tree alone hands out
    # a number a sibling clone already pushed. The scan is advisory -- it never
    # fails the write, it only ever raises the number, and when it could not run
    # (or ran on stale remote-tracking refs) it says so on stderr, once.
    consult = st.config.allocate_from == "refs"
    if args.area is not None:
        problem = _area_problem(st, args.area)
        if problem:
            return _die(f"refusing to write the record: {problem}")
    number = st.next_number(consult_refs=consult)
    if consult:
        for line in st.ref_notices():
            print(f"reg new: {line}", file=sys.stderr)
    meta: dict[str, object] = {
        "id": record_mod.format_id(kind.name, number),
        "kind": kind.name,
        "title": args.title,
        "disposition": disposition,
    }
    # The other half of every supersession is resolved BEFORE a number is
    # allocated, so a refusal leaves no record behind (TODO-0430).
    others: list = []
    for token in ([args.superseded_by] if args.superseded_by else []) + list(args.supersedes):
        other, err = _one_record(st, token)
        if err:
            return _die(err)
        # A record named twice in --supersedes is one supersession, not two:
        # the second was computed from the stale first and overwrote it.
        if any(o is other for o in others[1 if args.superseded_by else 0:]):
            continue
        others.append(other)
    # `reg supersede`'s refusal, which `new` lacked: the record replacing this
    # one may not be, or lead through superseded_by to, one this one replaces.
    # Written, that is a cycle lint blocks, around a number never reused.
    if args.superseded_by:
        succ = others[0]
        for old in others[1:]:
            if old is succ or _loops_back(st, old.id, succ.id):
                return _die(f"refusing to write the record: {succ.id} would supersede it "
                            f"while it supersedes {old.id}, and {succ.id} "
                            + ("is " if old is succ else "leads back to ")
                            + f"{old.id}: a supersession cycle")
    for key, val in (("area", args.area), ("value", args.value), ("reason", args.reason),
                     ("reopen_when", args.reopen_when),
                     ("check", args.check),
                     ("superseded_by", others[0].id if args.superseded_by else None)):
        if val:
            meta[key] = val
    meta["affects"] = [g.strip() for g in args.affects]
    if args.symbol:
        meta["symbols"] = [y.strip() for y in args.symbol]
    if args.pattern:
        meta["pattern"] = args.pattern
        # Written only when there IS one. The `or ""` this replaces satisfied
        # the missing-gloss rule with an empty string, so `--pattern P` alone
        # produced a record that linted clean and said nothing about the shape
        # it claimed to be an instance of -- exactly what the gloss exists to
        # prevent when the global pattern is later rewritten.
        if args.pattern_gloss:
            meta["pattern_gloss"] = args.pattern_gloss
    meta["created"] = args.created or datetime.date.today().isoformat()
    if disposition == "in-progress":
        meta["since"] = meta["created"]

    rec = Record(meta=meta, body=args.body or kind.body_prompt)
    rec.number = number
    rec.prefix = kind.prefix

    problems = rec.validate()
    if problems and not args.allow_incomplete:
        lines = "\n".join(f"  {rule}: {msg}" for rule, msg in problems)
        return _die(f"refusing to write an invalid record:\n{lines}\n"
                    "(fix the flags, or pass --allow-incomplete to scaffold anyway)")

    # Each supersession, computed against the record as it will be written.
    pairs = []
    try:
        if args.superseded_by:
            succ = others[0]
            _, succ2 = record_mod.supersede(rec, succ, partial=True)
            pairs.append((succ, succ2))
        for old in others[1 if args.superseded_by else 0:]:
            old2, rec = record_mod.supersede(old, rec)
            pairs.append((old, old2))
    except record_mod.ChangeRefused as exc:
        return _die("refusing to write the record:\n"
                    + "\n".join(f"  {p}" for p in exc.problems))

    try:
        path = st.write(rec)
    except store_mod.StoreError as exc:
        return _die(str(exc))
    print(f"{rec.id}  {path}")
    # Warned, not refused: anchoring a record to a file that does not exist
    # yet is a documented use. But lint's `dangling-glob` BLOCKS the commit
    # until it does, and learning that at commit time, from another tool, is
    # the surprise this removes (TODO-0442).
    for problem in _anchor_problems(st, [g for g in rec.affects if g], rec.symbols):
        print(f"reg new: {problem}; `reg lint` blocks the commit until it is fixed",
              file=sys.stderr)
    _warn_unmatched(st, rec.affects, "new")
    for before, after in pairs:
        after.meta["updated"] = _today()
        try:
            st.write(after, overwrite=True)
        except store_mod.StoreError as exc:
            return _die(str(exc))
        print(f"{after.id}  {after.path}  (supersession recorded)")
    if problems:
        print("\nincomplete, and recorded as such:", file=sys.stderr)
        for rule, msg in problems:
            print(f"  {rule}: {msg}", file=sys.stderr)
    return EXIT_OK


# ---------------------------------------------------------------------------
# query / show
# ---------------------------------------------------------------------------

#: How many withheld records may be NAMED in a truncation tail. Detail is
#: truncatable and existence is not -- but "not" has to stop somewhere, and a
#: repo-wide `--open` with 144 hits produced a 4 KB tail of bare ids, which is
#: the same budget failure one level down. A file anchors a handful of records,
#: so on the path that matters (the hook, per file) this cap is never reached
#: and every governing record is still named. Past it, the count and the command
#: are the honest answer.
NAME_CAP = 40


def _name_tail(rest) -> list[str]:
    """The two lines that say what is being withheld. Never an empty list.

    A bare count says something exists without saying WHAT, which a reader
    cannot tell apart from nothing existing -- and that is how a `done` record
    goes unseen and its work gets reported as outstanding.
    """
    named = rest[:NAME_CAP]
    names = "  ".join(f"{r.id}[{r.disposition}]" for r in named)
    over = len(rest) - len(named)
    if over:
        names += f"  (+{over} further, not named -- too many to list)"
    return [f"- ... {len(rest)} more, NOT detailed: {names}"]


def _retired_tail(retired) -> list[str]:
    """The one line that says a settled record is still there. [] when none.

    A `superseded` ADR and a `done` deferral are decided: re-reading their
    reasoning costs budget that a live record needs, and the model does not have
    to act on them. What it DOES have to know is that they exist -- the failure
    this whole tail family exists for is a reader who cannot see a record and
    therefore asserts the opposite of what it says. An id and a disposition is
    ~22 characters and is the whole of what a retired record is owed.

    Deliberately NOT capped at NAME_CAP the way `_name_tail` is: retirement is
    per file, a file anchors a handful of records, and a cap here would hide the
    existence this line exists to preserve.
    """
    if not retired:
        return []
    names = "  ".join(f"{r.id}[{r.disposition}]" for r in retired)
    return [f"{len(retired)} retired: {names}"]


def _clip(text: str, cap: int) -> str:
    """Truncate a prose field, for COMPACT rendering only.

    Nothing is hidden: the record's path is printed on the line below and the
    whole field is one `reg show` away. What is bounded is how much of a SHARED
    budget any single field may spend, so that a verbose record cannot starve
    every file listed after it.

    The marker names the overflow rather than being a bare ellipsis, because a
    reader must be able to tell a field that was CUT from one written short. The
    first means "open the record"; the second means "this is all there is", and
    an ellipsis says neither.
    """
    if cap <= 0 or len(text) <= cap:
        return text
    return text[:cap].rstrip() + f" [...+{len(text) - cap} chars, see the record]"


def _render_record(rec, *, compact: bool, field_cap: int = 0) -> str:
    head = f"{rec.id}  [{rec.disposition}]  {rec.title}"
    if compact:
        out = [f"- {rec.id}  [{rec.disposition}]  {_clip(rec.title, field_cap)}"]
        if rec.meta.get("reason"):
            out.append(f"    why kept: {_clip(str(rec.meta['reason']), field_cap)}")
        if rec.meta.get("reopen_when"):
            out.append(f"    reopens if: {_clip(str(rec.meta['reopen_when']), field_cap)}")
        if rec.meta.get("pattern_gloss"):
            out.append(f"    pattern: {_clip(str(rec.meta['pattern_gloss']), field_cap)}")
        out.append(f"    {rec.path}")
        return "\n".join(out)
    out = [head, f"    affects: {', '.join(rec.affects)}"]
    # Full mode only. The compact branch above is what the hook and `query`
    # emit, and it deliberately stops at the CLAIM: a check is run by `reg
    # verify`, by a person who asked for it, so shipping its text on every
    # prompt would spend the shared retrieval budget on something the reader of
    # an editing turn cannot act on.
    for key in ("area", "value", "reason", "reopen_when", "check", "superseded_by", "owner",
                "since", "updated"):
        if rec.meta.get(key):
            out.append(f"    {key}: {rec.meta[key]}")
    if rec.supersedes:
        out.append(f"    supersedes: {', '.join(rec.supersedes)}")
    out.append(f"    {rec.path}")
    return "\n".join(out)


#: Keys every record object carries even when the header omits them, with the
#: empty value of the header's own type. A consumer can then test a field
#: rather than first testing for the key -- and `superseded_by` is the one it
#: needs to follow a chain the human listing prints.
_JSON_DEFAULTS = {"reason": "", "reopen_when": "", "check": "", "created": "",
                  "superseded_by": "", "supersedes": [], "symbols": [], "updated": ""}


def _record_json(r, body: str | None = None) -> dict:
    """One record as a JSON object: EVERY header field, then the derived ones.

    It used to hand-pick eleven keys, so `created`, `superseded_by` and
    `symbols` were missing and each new field would have been missing too
    (TODO-0329). The header is the contract now, and the derived keys --
    `open`, `live_risk`, `path` -- are written last, so no header key can
    shadow them.
    """
    out = dict(_JSON_DEFAULTS)
    out.update(r.ordered_meta())
    out["kind"] = r.kind_name
    out.update({"open": r.is_open, "live_risk": r.is_live_risk, "path": r.path})
    if body is not None:
        out["body"] = body
    return out


def _as_json(records) -> str:
    import json
    return json.dumps([_record_json(r) for r in records], indent=2)


def _query_file(st, rel: str, given: str):
    """(records, label) for `query --file`: an exact path, a directory, or a glob.

    It answered for ONE exact path. A directory or a glob -- the natural way to
    ask "what governs this area before I change it" -- matched no anchor and
    printed "no records anchored to src/" at exit 0, and so did a typo: the
    confident "nothing governs this" the registry exists to refuse.

    A directory or glob is answered through the listing `lint` uses to decide
    whether an anchor resolves (`iter_repo_files(for_scan=False)`) and the
    matcher every other path->record question uses, so the two can never
    disagree. A record is also returned when one of its anchors, read as a
    path, falls inside the directory or matches the glob: an anchor may name a
    file that does not exist yet, and it governs that part of the tree too.

    A missing path stays a legitimate question for the same reason, so its
    records are still returned -- and it is always NAMED as missing, on stderr
    and in the label, the same way a path outside the repository is.
    """
    full = os.path.join(st.root, rel)
    # A path that exists is that path, whatever it spells: `app/[id]/page.tsx`
    # is a Next.js route, and read as a glob it matched nothing and answered
    # "no records" while the hook delivered them.
    is_glob = any(ch in rel for ch in "*?[") and not os.path.lexists(full)
    if not is_glob and not os.path.isdir(full):
        records = st.for_path(rel)
        label = f"anchored to {rel}"
        if not os.path.lexists(full):
            # Said whether or not anything matched: a typo under a broad
            # anchor (`setup_typo.sh` under `setup_*.sh`) returns records, and
            # without this line reads as an answer about a real file.
            print(f"reg query: {given}: no such file or directory in this repository"
                  + ("; showing the records whose anchors cover that path" if records else ""),
                  file=sys.stderr)
            label += " (no such file or directory)"
        return records, label
    if is_glob:
        def inside(p: str) -> bool:
            return anchors.match_glob(rel, p)
    else:
        prefix = "" if rel == "." else rel.rstrip("/") + "/"

        def inside(p: str) -> bool:
            return p.startswith(prefix)
    files = [f for f in (anchors.norm_rel(p) for p in
                         anchors.iter_repo_files(st.root, st.config.skip_dirs, for_scan=False))
             if inside(f)]
    found = {}
    for f in files:
        for rec in st.for_path(f):
            found.setdefault(rec.id, rec)
    for rec in st.records:
        if rec.id not in found and any(inside(anchors.norm_rel(g)) for g in rec.affects
                                       if g.strip()):
            found[rec.id] = rec
    # The order `for_path` gives one file: undecided first, then live risk,
    # newest first within each (ADR-0248).
    records = sorted(found.values(),
                     key=lambda r: (not r.is_open, not r.is_live_risk, -r.number))
    if is_glob:
        label = f"anchored to paths matching {rel} ({len(files)} file(s))"
        if not files and not records:
            print(f"reg query: {given}: matches no file in this repository", file=sys.stderr)
    else:
        label = f"anchored under {prefix or './'} ({len(files)} file(s))"
    return records, label


_SORT_KEYS = {
    "number": lambda r: r.number,
    "created": lambda r: (str(r.meta.get("created", "")), r.number),
    "kind": lambda r: (r.kind_name, r.number),
    "disposition": lambda r: (r.disposition, r.number),
}


#: The global patterns: beside this file in a checkout, inside reglib/ in a wheel.
PATTERNS_DIR = shipped.shipped_dir("patterns")
#: `reg bench --tasks` defaults to the twenty shipped fixtures.
BENCH_TASKS_DIR = shipped.shipped_dir(os.path.join("bench", "tasks"))


def _known_patterns() -> list[str]:
    try:
        names = os.listdir(PATTERNS_DIR)
    except OSError:
        return []
    return sorted(n[:6] for n in names if re.match(r"P-\d{4}-.*\.md$", n))


def _pattern_title(pid: str):
    """The H1 of a shipped pattern, or None. `# P-0001 -- the title`; the
    separator may be any run of `-`, `:` or an em-dash (U+2014)."""
    try:
        names = [n for n in os.listdir(PATTERNS_DIR) if n.startswith(pid + "-") and n.endswith(".md")]
    except OSError:
        return None
    if not names:
        return None
    try:
        with open(os.path.join(PATTERNS_DIR, sorted(names)[0]), encoding="utf-8") as fh:
            first = fh.readline().strip()
    except (OSError, UnicodeDecodeError):
        return None
    title = re.sub(rf"^#\s*{re.escape(pid)}\s*[\u2014:-]*\s*", "", first)
    return title or pid


def _all_dispositions() -> set:
    return {d for k in record_mod.KINDS.values() for d in k.disposition_names}


def _note_unreadable(st) -> None:
    """Name on stderr every record file that could not be parsed.

    Such a record is in no listing, so without this a header holding merge
    conflict markers made `query --json` print a shorter list, or `[]`, at exit
    0: "nothing open" and "could not read it" were one answer. On stderr
    because stdout is data, and printed under `--quiet` too. The hover mod
    reads the count off the first line (`unreadableCount` in cards.ts).
    """
    if st.errors:
        print(f"reg query: {len(st.errors)} record file(s) could not be read and are left "
              "out; run reg lint:\n"
              + "\n".join(f"  {e.path}: {e.message}" for e in st.errors), file=sys.stderr)


def cmd_query(args) -> int:
    st = _open_store(args)

    # Every filter narrows the one before it: they compose as AND, in any
    # combination. They used to be mutually exclusive, so "what is open among
    # the imported records" or "accepted, anchored under src/" was a usage
    # error, and the answer had to be assembled by hand from two listings
    # (TODO-0433). Output modes, below, still exclude each other -- they are
    # different answers, not narrower ones.
    if args.json and (args.compact or args.ids):
        return _die("query: --json cannot be combined with --compact or --ids", EXIT_USAGE)
    _note_unreadable(st)
    parts: list[str] = []
    if args.file:
        rel = anchors.repo_rel(st.root, args.file)
        if rel is None:
            # Named on BOTH channels. The stderr line is the diagnostic -- it
            # survives `-q`, which is the mode a script runs in -- and the
            # label keeps `--json` and the human listing honest, since "no
            # records anchored to /etc/hosts" on its own is the confident wrong
            # answer this resolver exists to stop printing.
            print(f"reg query: {args.file}: not in this repository",
                  file=sys.stderr)
            records = []
            label = f"anchored to {args.file} (outside this repository)"
        else:
            records, label = _query_file(st, rel, args.file)
        parts.append(label)
    else:
        records = sorted(st.records, key=lambda r: r.number)

    if args.open:
        records = [r for r in records if r.is_open]
        parts.append("still needing a decision")
    if args.disposition:
        # Refused by name, like --kind: an unknown disposition used to filter
        # to nothing and print "no records disposition acepted" at exit 0 -- a
        # typo read as an empty register.
        known = _all_dispositions()
        unknown = [d for d in args.disposition if d not in known]
        if unknown:
            print(f"unknown disposition(s): {', '.join(unknown)}. Known: "
                  f"{', '.join(sorted(known))}", file=sys.stderr)
            return EXIT_USAGE
        wanted_d = set(args.disposition)
        records = [r for r in records if r.disposition in wanted_d]
        parts.append(f"disposition {'/'.join(sorted(wanted_d))}")
    if args.imported:
        records = [r for r in records if r.meta.get("imported")]
        parts.append("imported and not yet triaged")

    kinds = getattr(args, "kind", None)
    if kinds:
        wanted, unknown = set(), []
        for k in kinds:
            name = k.strip().lower()
            if name in record_mod.KINDS:
                wanted.add(name)
                continue
            # Accept the PREFIX too -- FLBK, TODO, ASMP, ADR, CONS. Prefixes are
            # what a reader has in hand: they are what the ids, the filenames and
            # every citation are spelled with, and refusing them would make the
            # flag correct and unusable.
            kd = record_mod.kind_for_prefix(name)
            if kd is not None:
                wanted.add(kd.name)
            else:
                unknown.append(k)
        if unknown:
            # REFUSE, rather than filter to nothing. An unknown kind returning an
            # empty list is indistinguishable from a genuine "none of these", and
            # a silent empty is exactly how a mistyped filter gets read as good
            # news. Name the vocabulary so the next attempt is right.
            print(f"unknown kind(s): {', '.join(unknown)}. Known: "
                  f"{', '.join(sorted(record_mod.KINDS))}", file=sys.stderr)
            return EXIT_USAGE
        records = [r for r in records if r.kind_name in wanted]
        parts.append(f"kind {'/'.join(sorted(wanted))}")

    if args.area:
        # A name taken off the list still selects the records that have it:
        # relabelling them is what lint's `unknown-area` asks for. Any other
        # name is refused, for the reason an unknown --kind is.
        def area_of(r) -> str:
            return str(r.meta.get("area", "")).strip() or store_mod.NO_AREA

        known_a = [*st.config.areas,
                   *sorted({area_of(r) for r in st.records}
                           - {*st.config.areas, store_mod.NO_AREA}),
                   store_mod.NO_AREA]
        unknown = [a for a in args.area if a not in known_a]
        if unknown:
            print(f"unknown area(s): {', '.join(unknown)}. Known: {', '.join(known_a)}",
                  file=sys.stderr)
            return EXIT_USAGE
        records = [r for r in records if area_of(r) in args.area]
        parts.append(f"area {'/'.join(a for a in known_a if a in args.area)}")

    if args.pattern:
        # The reader `pattern:` never had (TODO-0328): a cross-repo shape exists
        # so its other instances can be found, and until this there was no way
        # to ask. A malformed id is refused like an unknown --kind; a well-formed
        # one this reg ships no file for still filters -- a record may cite a
        # pattern from a newer reg -- but says so, since an empty answer to a
        # typo'd number would otherwise read as "no other instances".
        wanted_p = []
        for pid in args.pattern:
            m = re.fullmatch(r"(?:[Pp]-?)?(\d{1,4})", pid.strip())
            if not m:
                return _die(f"query: --pattern takes an id like P-0001, not {pid!r}", EXIT_USAGE)
            pid = f"P-{int(m.group(1)):04d}"
            if _pattern_title(pid) is None:
                print(f"reg query: {pid} is not a pattern this reg ships "
                      f"(known: {', '.join(_known_patterns()) or 'none'})", file=sys.stderr)
            wanted_p.append(pid)
        records = [r for r in records if str(r.meta.get("pattern", "")).strip() in wanted_p]
        named = [f"{p} ({_pattern_title(p)})" if _pattern_title(p) else p for p in wanted_p]
        parts.append(f"citing pattern {' or '.join(named)}")

    if args.since:
        # `created` is the only date a record carries (TODO-0431), so this is
        # "created on or after", and the label says so rather than "since",
        # which would read as "changed since". Lint holds `created` to
        # YYYY-MM-DD, which is what makes a string comparison a date one.
        if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", args.since):
            return _die(f"query: --since takes YYYY-MM-DD, not {args.since!r}", EXIT_USAGE)
        dated = [r for r in records
                 if re.fullmatch(r"\d{4}-\d{2}-\d{2}", str(r.meta.get("created", "")))]
        if len(dated) != len(records):
            # Left out, and SAID: a record with no readable date is not
            # "older than the cut-off", and counting it either way would be
            # coercing unknown into an answer.
            print(f"reg query: {len(records) - len(dated)} record(s) have no readable "
                  f"created date and were left out by --since", file=sys.stderr)
        records = [r for r in dated if str(r.meta["created"]) >= args.since]
        parts.append(f"created on or after {args.since}")

    if args.changed_since:
        if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", args.changed_since):
            return _die(f"query: --changed-since takes YYYY-MM-DD, not {args.changed_since!r}",
                        EXIT_USAGE)
        # A record with no `updated` that was CREATED on or after the date has
        # certainly changed since; one created before it may or may not have,
        # and that is said rather than answered (TODO-0431).
        kept, unknown = [], 0
        for r in records:
            when = str(r.meta.get("updated") or "")
            if not when:
                created = str(r.meta.get("created", ""))
                if created >= args.changed_since:
                    when = created
                else:
                    unknown += 1
                    continue
            if when >= args.changed_since:
                kept.append(r)
        if unknown:
            print(f"reg query: {unknown} record(s) predate {args.changed_since} and carry no "
                  "`updated` date, so whether they changed since is unknown; they were left "
                  "out", file=sys.stderr)
        records = kept
        parts.append(f"changed on or after {args.changed_since}")

    if args.stale is not None:
        if args.stale < 0:
            return _die("query: --stale takes a number of days, 0 or more", EXIT_USAGE)
        cutoff = (datetime.date.today() - datetime.timedelta(days=args.stale)).isoformat()
        stale = [r for r in records if _is_stale(r, cutoff)]
        undated = sum(1 for r in stale if not r.meta.get("since"))
        if undated:
            print(f"reg query: {undated} in-progress record(s) carry no `since` date and are "
                  "listed as stale: undated is not fresh", file=sys.stderr)
        records = stale
        parts.append(f"in-progress for more than {args.stale} day(s)")

    if args.grep:
        needle = args.grep.casefold()
        hits = []
        for r in records:
            try:
                body = r.body
            except record_mod.BodyUnreadable as exc:
                return _die(f"{exc.path}: {exc.message}")
            hay = "\n".join((r.id, r.title, str(r.meta.get("reason", "")),
                             str(r.meta.get("reopen_when", "")), body))
            if needle in hay.casefold():
                hits.append(r)
        records = hits
        parts.append(f"mentioning {args.grep!r}")

    label = ", ".join(parts) if parts else "all records"

    if args.sort:
        records = sorted(records, key=_SORT_KEYS[args.sort], reverse=args.reverse)
    elif args.reverse:
        records = list(reversed(records))

    if args.summary:
        return _print_summary(records, label, args.json)

    # A limit that cuts says it cut, on stderr for --json and --ids (whose
    # stdout is data) and in the label otherwise. A truncated listing that
    # looks complete is the same confident wrong answer as a silent empty one.
    if args.limit is not None:
        if args.limit < 1:
            return _die("query: --limit must be at least 1", EXIT_USAGE)
        total = len(records)
        if total > args.limit:
            records = records[:args.limit]
            label += f" (first {args.limit} of {total})"
            if args.json or args.ids:
                print(f"reg query: showing {args.limit} of {total} (--limit)", file=sys.stderr)

    if args.json:
        print(_as_json(records))
        return EXIT_OK

    if args.ids:
        for r in records:
            print(r.id)
        return EXIT_OK

    if not records:
        if not args.quiet:
            print(f"no records {label}")
        return EXIT_OK

    if args.compact:
        budget = args.budget if args.budget is not None else st.config.hook_budget
        header = f"{len(records)} registry record(s) {label}:"
        chunks, total, shown = [header], len(header), 0
        for rec in records:
            piece = _render_record(rec, compact=True,
                                   field_cap=st.config.hook_field_cap)
            if budget and total + len(piece) + 1 > budget and shown:
                # Same rule as the hook path: detail is truncatable, EXISTENCE is
                # not. Name every withheld record with its disposition, so that a
                # spent budget can never be read as an empty registry. `reg show`
                # rather than `--file`, because this branch is also reached by
                # `--open` and `--disposition`, where `args.file` is None and the
                # old line printed the literal "reg query --file None".
                rest = records[shown:]
                chunks.extend(_name_tail(rest))
                chunks.append("    read any with: reg show <id>")
                break
            chunks.append(piece)
            total += len(piece) + 1
            shown += 1
        print("\n".join(chunks))
        return EXIT_OK

    print(f"{len(records)} record(s) {label}\n")
    for rec in records:
        print(_render_record(rec, compact=False))
        print()
    return EXIT_OK



#: In-progress for longer than this many days is stale (SCHEMA.md: a long-held
#: `in-progress` is flagged in reports). An annotation, never a review cycle.
STALE_DAYS = 30


def _is_stale(rec, cutoff: str) -> bool:
    """In progress since before `cutoff`, or with no `since` at all."""
    if rec.disposition != "in-progress":
        return False
    since = str(rec.meta.get("since") or "")
    return not since or since < cutoff


def _print_summary(records, label: str, as_json: bool) -> int:
    """Counts by kind x disposition over whatever the filters selected."""
    cutoff = (datetime.date.today() - datetime.timedelta(days=STALE_DAYS)).isoformat()
    stale = sum(1 for r in records if _is_stale(r, cutoff))
    counts: dict[str, dict[str, int]] = {}
    for r in records:
        row = counts.setdefault(r.kind_name, {})
        row[r.disposition] = row.get(r.disposition, 0) + 1
    if as_json:
        import json
        print(json.dumps({"total": len(records), "open": sum(r.is_open for r in records),
                          "stale": stale, "by_kind": counts}, indent=2, sort_keys=True))
        return EXIT_OK
    print(f"{len(records)} record(s) {label}")
    if not records:
        return EXIT_OK
    # Every open-state column before every closed one, across all kinds, so
    # the numbers that need a human sit together at the left of the table.
    # Within each half, the kinds' own disposition order.
    order: list[str] = []
    for want_open in (True, False):
        for kind in sorted(counts):
            for d in record_mod.KINDS[kind].dispositions:
                if ((d.state == "open") == want_open and d.name in counts[kind]
                        and d.name not in order):
                    order.append(d.name)
    width = max(len(d) for d in order)
    kw = max(len(k) for k in counts)
    print()
    print(" " * (kw + 2) + " ".join(d.rjust(max(width, 5)) for d in order) + "  total")
    for kind in sorted(counts):
        row = counts[kind]
        cells = " ".join((str(row[d]) if d in row else ".").rjust(max(width, 5)) for d in order)
        print(f"{kind.ljust(kw)}  {cells}  {sum(row.values()):5d}")
    print(f"\n{sum(r.is_open for r in records)} open")
    if stale:
        print(f"{stale} in progress for more than {STALE_DAYS} days (reg query --stale)")
    return EXIT_OK


def cmd_show(args) -> int:
    st = _open_store(args)
    hits = st.get(args.id)
    if not hits:
        gone = st.tombstone_for(args.id)
        if gone:
            if args.json:
                import json
                print(json.dumps([{"id": gone.id, "removed": gone.removed,
                                   "disposition": gone.disposition, "path": gone.path,
                                   "replaced_by": gone.replaced_by or None,
                                   "title": gone.title}], indent=2))
                return EXIT_OK
            print(f"{gone.id}  removed {gone.removed}, was {gone.disposition}: {gone.title}")
            if gone.replaced_by:
                print(f"replaced by:  {gone.replaced_by}")
            print(f"text:         {_recover_hint(gone)}")
            return EXIT_OK
        return _die(f"no record matching {args.id!r}")
    if len(hits) > 1:
        print(f"reg: {len(hits)} records share that number:", file=sys.stderr)
    out: list[dict] = []
    for rec in hits:
        # Read BEFORE the path line, so a record that cannot be read produces a
        # refusal rather than a header followed by one. The body arrives here
        # rather than in `Store.load`'s error list because it is deferred (see
        # record.DeferredBody), and the two wrong answers are a traceback and a
        # silently empty body -- the second reads as a record with no prose.
        try:
            body = rec.body
        except record_mod.BodyUnreadable as exc:
            return _die(f"{exc.path}: {exc.message}")
        if args.json:
            out.append(_record_json(rec, body))
            continue
        print(f"--- {rec.path}")
        print(frontmatter.render(rec.ordered_meta(), body))
    if args.json:
        # A list, always: a number held twice returns both, and a consumer
        # that had to branch on list-or-object would get it wrong on exactly
        # the collision it most needs to see.
        import json
        print(json.dumps(out, indent=2))
    return EXIT_OK


# ---------------------------------------------------------------------------
# set -- change an existing record (TODO-0429)
# ---------------------------------------------------------------------------

def _today() -> str:
    return datetime.date.today().isoformat()


def _same_content(a, b) -> bool:
    """True when two records say the same thing, however either is formatted."""
    return a.ordered_meta() == b.ordered_meta() and a.body == b.body


def _one_record(st, token: str):
    """(record, None) for exactly one readable record, else (None, message).

    A supplied prefix must match -- `Store.get` resolves by number and treats
    the prefix as a filter it may drop, which is right for a marker and wrong
    for a command about to rewrite a file.
    """
    hits = st.get(token)
    parsed = record_mod.parse_id(token)
    if parsed and parsed[0]:
        hits = [r for r in hits if r.prefix == parsed[0]]
    if not hits:
        return None, f"no record matching {token!r}"
    if len(hits) > 1:
        return None, (f"{len(hits)} records share that number: "
                      + ", ".join(r.path for r in hits)
                      + "\nrun `reg renumber --collisions` first")
    try:
        hits[0].body  # a record that cannot be read is refused, never rewritten blank
    except record_mod.BodyUnreadable as exc:
        return None, f"{exc.path}: {exc.message}"
    return hits[0], None


def _loops_back(st, old_id: str, new_id: str) -> bool:
    """True when `new_id`'s own superseded_by chain already reaches `old_id`."""
    seen, cur = set(), new_id
    while cur and cur not in seen:
        if cur == old_id:
            return True
        seen.add(cur)
        rec, _ = _one_record(st, cur)
        cur = rec.superseded_by if rec else ""
    return False


def _anchor_problems(st, affects=(), symbols=(), flag_affects="--affects",
                     flag_symbol="--symbol") -> list[str]:
    """Why lint blocks these new anchors, one line each: an anchor into an
    excluded directory (`excluded-anchor`) or a symbol that does not resolve
    (`bad-symbol`). `reg set --add-symbol` refuses on them (ADR-0522); `reg new`
    and `--add-affects` scaffold the record and lint judges it, so they say so
    when they write, rather than leave it to be learned at commit time.
    """
    refusals = []
    for glob in affects:
        excluded = anchors.skipped_dir_in_path(glob, st.config.skip_dirs, for_anchor=True)
        if excluded:
            refusals.append(f"{flag_affects} {glob!r}: it enters excluded directory "
                            f"{excluded!r}, which lint never reads")
    for sym in symbols:
        excluded = anchors.skipped_dir_in_path(sym.partition("::")[0].strip(),
                                               st.config.skip_dirs, for_anchor=True)
        ok, detail = ((False, f"it enters excluded directory {excluded!r}") if excluded
                      else anchors.resolve_symbol(st.root, sym))
        if not ok:
            refusals.append(f"{flag_symbol} {sym!r}: {detail}")
    return refusals


def _warn_unmatched(st, globs, cmd: str) -> None:
    """Lint's `dangling-glob` said at write time, with lint's own matcher (TODO-0442)."""
    for glob in globs:
        if anchors.skipped_dir_in_path(glob, st.config.skip_dirs, for_anchor=True):
            continue   # reported as excluded, which lint reports instead
        normal = lint_mod._normalise_glob(glob)
        if normal and not lint_mod._glob_hits_anything(st.root, normal, None):
            print(f"reg {cmd}: affects glob {glob!r} matches no file yet; `reg lint` "
                  f"blocks the commit (dangling-glob) until it does", file=sys.stderr)


def _area_problem(st, name: str) -> str | None:
    """Why a record here may not be given the area ``name``, or None when it may."""
    if not st.config.areas:
        return (f"--area {name!r}: this repository lists no areas; name them under "
                f"`areas:` in {store_mod.CONFIG_PATH}")
    if name not in st.config.areas:
        return (f"--area {name!r} is not one of {', '.join(st.config.areas)} (`areas:` in "
                f"{store_mod.CONFIG_PATH})")
    return None


def cmd_set(args) -> int:
    """Change a record's disposition or fields, re-applying `reg new`'s rules.

    Before this, every close was a hand edit, so the per-disposition rules --
    `done` needs a falsifier, `wontfix` a reason -- were enforced at creation
    and never again. The write goes through `Store.write`, the one path a record
    reaches disk by, so it is read back before it replaces anything and lands by
    rename.
    """
    st = _open_store(args)
    rec, err = _one_record(st, args.id)
    if err:
        return _die(err)

    append = args.append_body
    if append == "-":
        append = sys.stdin.read()
    fields = {"area": args.area, "value": args.value, "reason": args.reason,
              "reopen_when": args.reopen_when, "check": args.check,
              "owner": args.owner, "since": args.since}
    anchors_given = (args.add_affects or args.drop_affects or args.add_symbol
                     or args.drop_symbol)
    if (args.disposition is None and not any(v is not None for v in fields.values())
            and not anchors_given and not args.unset and append is None
            and not args.replace_body):
        return _die("nothing to change; give --disposition, a field, --add-affects, "
                    "--drop-affects, --add-symbol, --drop-symbol, --unset, "
                    "--append-body or --replace-body", EXIT_USAGE)

    refusals: list[str] = []
    if args.area is not None:
        problem = _area_problem(st, args.area)
        if problem:
            refusals.append(problem)
    if args.since is not None and not re.match(r"^\d{4}-\d{2}-\d{2}$", args.since):
        refusals.append(f"--since {args.since!r} is not YYYY-MM-DD")
    # Stripped as they are resolved: `src/a.py::f ` resolved as `src/a.py::f`,
    # passed the duplicate check, and was written beside it.
    args.add_symbol = [s.strip() for s in args.add_symbol if s.strip()]
    args.add_affects = [g.strip() for g in args.add_affects if g.strip()]
    # Resolved here, not left to lint: an added symbol is most often the repair
    # of a bad-symbol, and writing another one would only move the error.
    refusals += _anchor_problems(st, symbols=[s for s in args.add_symbol if s not in rec.symbols],
                                 flag_symbol="--add-symbol")
    try:
        new = record_mod.apply_changes(
            rec, disposition=args.disposition, fields=fields,
            add_affects=args.add_affects, drop_affects=args.drop_affects,
            add_symbols=args.add_symbol, drop_symbols=args.drop_symbol,
            unset=args.unset, keep=args.keep,
            append_body=append, replace_body=[tuple(p) for p in args.replace_body],
            today=_today())
    except record_mod.ChangeRefused as exc:
        refusals.extend(exc.problems)
    if refusals:
        return _die(f"refusing to change {rec.id}:\n"
                    + "\n".join(f"  {p}" for p in refusals))

    problems = new.validate()
    if problems:
        lines = "\n".join(f"  {rule}: {msg}" for rule, msg in problems)
        return _die(f"refusing to write {rec.id}; the result would be invalid:\n{lines}")

    if _same_content(new, rec):
        print(f"{rec.id}  unchanged: it already says that")
        return EXIT_OK
    new.meta["updated"] = _today()
    full = os.path.join(st.root, rec.path)
    with open(full, encoding="utf-8") as fh:
        before = fh.read()
    after = frontmatter.render_checked(new.ordered_meta(), new.body)
    if args.dry_run:
        import difflib
        sys.stdout.writelines(difflib.unified_diff(
            before.splitlines(keepends=True), after.splitlines(keepends=True),
            fromfile=f"a/{rec.path}", tofile=f"b/{rec.path}"))
        return EXIT_OK

    try:
        st.write(new, overwrite=True)
    except store_mod.StoreError as exc:
        return _die(str(exc))
    moved = (f"  {rec.disposition} -> {new.disposition}"
             if new.disposition != rec.disposition else "")
    print(f"{rec.id}  {rec.path}{moved}")
    added = [g for g in new.affects if g not in rec.affects]
    for problem in _anchor_problems(st, added, flag_affects="--add-affects"):
        print(f"reg set: {problem}; `reg lint` blocks the commit (excluded-anchor)",
              file=sys.stderr)
    _warn_unmatched(st, added, "set")
    # A dropped anchor is coverage that went: the hook stops delivering the
    # record there, and nothing fails to say so (ADR-0522).
    for gone in ([g for g in rec.affects if g not in new.affects]
                 + [y for y in rec.symbols if y not in new.symbols]):
        print(f"reg set: {rec.id} is no longer anchored to {gone}", file=sys.stderr)
    # Said, never hidden: a hand-edited header comes back in canonical form, so
    # the diff can touch lines the command did not name.
    if frontmatter.render_checked(rec.ordered_meta(), rec.body) != before:
        print(f"reg set: {rec.path} was also rewritten to canonical form "
              "(quoting, field order, trailing lines)", file=sys.stderr)
    if record_mod.placeholder_line(rec.body) and not record_mod.placeholder_line(new.body):
        print(f"reg set: the body of {rec.id} no longer opens with the placeholder line "
              "reg new wrote", file=sys.stderr)
    if st.config.render_targets:
        print("reg set: rendered rules files may now be stale; run `reg render`",
              file=sys.stderr)
    return EXIT_OK


def _write_pair(st, pairs, *, dry_run: bool) -> int:
    """Validate every (before, after) record, then write them all -- or none.

    Validation and rendering happen for every record before the first byte is
    written, so a refusal never leaves one half of a supersession on disk. The
    writes themselves are one rename each; if the second fails, the first
    stands, and `supersede-asymmetric` names the half that is missing.
    """
    rendered = []
    for before, after in pairs:
        # A half that already said this is left alone, byte for byte: a
        # repair of a one-sided supersession must not reformat -- or re-date --
        # the side that was right.
        if _same_content(after, before):
            continue
        after.meta["updated"] = _today()
        problems = after.validate()
        if problems:
            lines = "\n".join(f"  {rule}: {msg}" for rule, msg in problems)
            return _die(f"refusing to write {after.id}; the result would be invalid:\n{lines}")
        with open(os.path.join(st.root, before.path), encoding="utf-8") as fh:
            text = fh.read()
        rendered.append((before, after, text,
                         frontmatter.render_checked(after.ordered_meta(), after.body)))
    if dry_run:
        import difflib
        for before, _after, text, new_text in rendered:
            sys.stdout.writelines(difflib.unified_diff(
                text.splitlines(keepends=True), new_text.splitlines(keepends=True),
                fromfile=f"a/{before.path}", tofile=f"b/{before.path}"))
        return EXIT_OK
    for before, after, text, new_text in rendered:
        try:
            st.write(after, overwrite=True)
        except store_mod.StoreError as exc:
            return _die(str(exc))
        moved = (f"  {before.disposition} -> {after.disposition}"
                 if after.disposition != before.disposition else "")
        print(f"{after.id}  {after.path}{moved}")
    if st.config.render_targets:
        print("reg: rendered rules files may now be stale; run `reg render`",
              file=sys.stderr)
    return EXIT_OK


def cmd_supersede(args) -> int:
    """Record that NEW replaces OLD, on both records (TODO-0430)."""
    st = _open_store(args)
    old, err = _one_record(st, args.old)
    if err:
        return _die(err)
    new, err = _one_record(st, args.new)
    if err:
        return _die(err)
    refusals: list[str] = []
    if old.id != new.id and _loops_back(st, old.id, new.id):
        refusals.append(f"{new.id} is itself superseded, through a chain that reaches "
                        f"{old.id}; this would make a loop")
    try:
        old2, new2 = record_mod.supersede(old, new, partial=args.partial)
    except record_mod.ChangeRefused as exc:
        refusals.extend(exc.problems)
    if refusals:
        return _die(f"refusing to supersede {old.id} with {new.id}:\n"
                    + "\n".join(f"  {p}" for p in refusals))
    return _write_pair(st, [(old, old2), (new, new2)], dry_run=args.dry_run)


# ---------------------------------------------------------------------------
# refs -- what a record cites, what cites it, and its supersession chain (TODO-0432)
# ---------------------------------------------------------------------------

def _supersession_chain(st, rec) -> list[list[str]]:
    """Levels from the oldest predecessors to the last successor, `rec` among them.

    Backwards is a tree -- one decision may replace several -- so each level is a
    list; forwards is a line, since a record has one `superseded_by`. `seen`
    bounds both walks: lint refuses a loop, but this must terminate on a
    hand-edited tree lint has not yet seen.
    """
    by_id = {r.id: r for r in st.records if r.id}
    seen = {rec.id}
    back: list[list[str]] = []
    level = [rec.id]
    while True:
        prev = []
        for rid in level:
            for p in by_id[rid].supersedes if rid in by_id else []:
                if p not in seen:
                    seen.add(p)
                    prev.append(p)
        if not prev:
            break
        back.insert(0, prev)
        level = prev
    fwd: list[list[str]] = []
    cur = rec.superseded_by
    while cur and cur not in seen:
        seen.add(cur)
        fwd.append([cur])
        cur = by_id[cur].superseded_by if cur in by_id else ""
    return back + [[rec.id]] + fwd


def cmd_refs(args) -> int:
    """Answer "what cites this record?" before it is retired, reworded or renumbered."""
    st = _open_store(args)
    if not st.get(args.id) and st.tombstone_for(args.id) and not args.json:
        return _cmd_refs_removed(st, st.tombstone_for(args.id))
    rec, err = _one_record(st, args.id)
    if err:
        return _die(err)
    cites = lint_mod.record_citations(rec, rec.body, structural=False)
    cited_by, unread = [], 0
    for r in st.records:
        if not r.id or r.id == rec.id:
            continue
        try:
            body = r.body
        except record_mod.BodyUnreadable:
            unread += 1
            continue
        if rec.id in lint_mod.record_citations(r, body, structural=False):
            cited_by.append(r)
    cited_by.sort(key=lambda r: (r.id.split("-")[-1], r.id))
    if unread:
        # Not searched is not "does not cite": say how many, rather than let a
        # short list read as complete.
        print(f"reg refs: {unread} record(s) could not be read and were not searched",
              file=sys.stderr)
    chain = _supersession_chain(st, rec)
    by_id = {r.id: r for r in st.records if r.id}

    if args.json:
        import json
        print(json.dumps({
            "id": rec.id,
            "cites": cites,
            "cited_by": [{"id": r.id, "disposition": r.disposition, "title": r.title}
                         for r in cited_by],
            "chain": chain,
        }, indent=2))
        return EXIT_OK

    def label(rid: str) -> str:
        # A decision that names a successor yet is not `superseded` was replaced
        # only in part; other kinds have no `superseded` to be in.
        r = by_id.get(rid)
        if r and r.superseded_by and r.kind_name == "decision" \
                and r.disposition != "superseded":
            return f"{rid} (partial)"
        return rid

    print(f"{rec.id}  [{rec.disposition}]  {rec.title}")
    print(f"cites:        {', '.join(cites) if cites else 'none'}")
    if not cited_by:
        print("cited by:     none")
    for i, r in enumerate(cited_by):
        head = "cited by:     " if i == 0 else " " * 14
        print(f"{head}{r.id}  [{r.disposition}]  {r.title}")
    if len(chain) > 1:
        print("supersession: " + " -> ".join(", ".join(label(x) for x in lvl) for lvl in chain))
    return EXIT_OK


def _prose_citers(st, rid: str) -> list:
    """Every readable record whose prose cites `rid` (exact id, as lint reads it).

    Not searched is not "does not cite": a record whose body cannot be read is
    counted and said on stderr, as `reg refs` does, rather than dropped.
    """
    out, unread = [], 0
    for r in st.records:
        if r.id == rid:
            continue
        try:
            body = r.body
        except record_mod.BodyUnreadable:
            unread += 1
            continue
        if rid in lint_mod.record_citations(r, body, structural=False):
            out.append(r)
    if unread:
        print(f"reg: {unread} record(s) could not be read and were not searched for {rid}",
              file=sys.stderr)
    return out


def _drop_acks(root: str, subjects: set) -> None:
    """Remove `.reg/lint-acks` lines whose subject is in `subjects`; comments stay."""
    path = os.path.join(root, ".reg", "lint-acks")
    try:
        with open(path, "r", encoding="utf-8") as fh:
            lines = fh.read().splitlines(True)
    except (OSError, UnicodeDecodeError):
        return
    kept = [ln for ln in lines
            if ln.lstrip().startswith("#") or not ln.split() or ln.split()[0] not in subjects]
    if kept != lines:
        atomic.atomic_write_text(path, "".join(kept))


def _recover_hint(t) -> str:
    import shlex
    return (f"git log --diff-filter=D -1 --format=%h -- {shlex.quote(t.path)}   "
            f"# then: git show <that>^:{t.path}")


def _cmd_refs_removed(st, t) -> int:
    """`reg refs` on a retired id: who still mentions it, and where its text is."""
    citers = _prose_citers(st, t.id)
    print(f"{t.id}  [removed {t.removed}, was {t.disposition}]  {t.title}")
    if not citers:
        print("cited by:     none")
    for i, r in enumerate(citers):
        head = "cited by:     " if i == 0 else " " * 14
        print(f"{head}{r.id}  [{r.disposition}]  {r.title}")
    print(f"text:         {_recover_hint(t)}")
    return EXIT_OK


# ---------------------------------------------------------------------------
# retire -- take a record out, keep its number (ADR-0520)
# ---------------------------------------------------------------------------

def cmd_retire(args) -> int:
    """Delete one record and write its tombstone, unless something still points at it."""
    with store_mod.allocation_lock(args.root):
        return _cmd_retire_locked(args)


def _cmd_retire_locked(args) -> int:
    import shlex
    st = _open_store(args)
    if not st.get(args.id):
        gone = st.tombstone_for(args.id)
        if gone:
            return _die(f"{gone.id} is already removed ({gone.removed}, "
                        f"{tombstones_mod.TOMBSTONES_PATH})")
    if st.tombstone_errors:
        return _die(f"{tombstones_mod.TOMBSTONES_PATH} has unreadable lines; "
                    "run `reg lint` and fix them first")
    # An unreadable record could hold the marker-free claim that blocks this
    # retire -- a superseded_by naming it -- and nothing could see it.
    if st.errors:
        return _die("refusing to retire while records cannot be read:\n"
                    + "\n".join(f"  {e.path}: {e.message}" for e in st.errors))
    rec, err = _one_record(st, args.id)
    if err:
        return _die(err)
    replaced = ""
    if args.replaced_by:
        succ, err = _one_record(st, args.replaced_by)
        if err:
            return _die(f"--replaced-by: {err}")
        if succ.id == rec.id:
            return _die("--replaced-by names the record being retired")
        if succ.disposition in st.config.hook_hide_dispositions:
            return _die(f"--replaced-by {succ.id} is {succ.disposition}; name the live "
                        "record that carries the reasoning now")
        replaced = succ.id

    # What still points at the record. A marker claims the record governs a
    # line, and a successor's superseded_by is a live record's claim; neither
    # can be left naming nothing, so both refuse. Prose is history and stays.
    blockers: list[str] = []
    record_paths = {anchors.norm_rel(r.path) for r in st.records}
    excludes = list(st.config.marker_exclude)
    files = [rel for rel in anchors.iter_repo_files(st.root, st.config.skip_dirs, for_scan=True)
             if anchors.norm_rel(rel) not in record_paths
             and not (excludes and anchors.record_matches_path(excludes, anchors.norm_rel(rel)))]
    for rel, line_no, token in anchors.scan_markers(st.root, files):
        parsed = record_mod.parse_id(token)
        if parsed and parsed[1] == rec.number:
            blockers.append(f"  {rel}:{line_no}: @reg {token}")
    for r in st.records:
        if r.superseded_by == rec.id:
            blockers.append(f"  {r.path}: superseded_by: {rec.id}")
    if blockers:
        return _die(f"refusing to retire {rec.id}; these still point at it:\n"
                    + "\n".join(blockers)
                    + "\nrepoint or drop them first (a marker to a successor, or the record "
                    "it replaced retired instead)")

    citers = _prose_citers(st, rec.id)
    live = rec.disposition not in st.config.hook_hide_dispositions
    tomb = tombstones_mod.Tombstone(
        id=rec.id, number=rec.number, removed=_today(), disposition=rec.disposition,
        path=anchors.norm_rel(rec.path), replaced_by=replaced, title=rec.title)
    try:
        tombstones_mod.format_line(tomb)
    except ValueError as exc:
        return _die(f"cannot write a tombstone for {rec.id}: {exc}")

    if live:
        print(f"reg retire: warning: {rec.id} is {rec.disposition}, still in force; "
              "retire is meant for settled records", file=sys.stderr)
    if citers:
        print(f"reg retire: {len(citers)} record(s) cite it in prose "
              f"({', '.join(r.id for r in citers)}); those mentions now resolve to the "
              "tombstone", file=sys.stderr)
    if args.dry_run:
        print(f"would retire {rec.id}: delete {tomb.path}, add it to "
              f"{tombstones_mod.TOMBSTONES_PATH}")
        return EXIT_OK

    # Tombstone FIRST: a crash between the two leaves a tombstone beside a
    # file, which lint reports as tombstone-collision -- never a file gone
    # with its number free.
    # A tombstone already here for this id is an interrupted retire: finish
    # the delete, and do not write the line a second time.
    if not any(t.id == rec.id for t in st.tombstones):
        try:
            tombstones_mod.append(st.root, tomb)
        except (OSError, ValueError) as exc:
            return _die(f"cannot write {tombstones_mod.TOMBSTONES_PATH}: {exc}")
    try:
        os.remove(os.path.join(st.root, rec.path))
    except OSError as exc:
        return _die(f"tombstone written, but {rec.path} could not be deleted: {exc}; "
                    "delete it by hand")
    # The record's own grandfathering goes with it, or the next lint reports it
    # as stale-baseline -- after every clean retire of a long record.
    base = budget_mod.load_baseline(st.root)
    kept = {k for k in base if k[0] != rec.id}
    if kept != base:
        budget_mod.write_baseline(st.root, kept)
    # Likewise its acknowledgements, which would otherwise be bad-ack.
    _drop_acks(st.root, {rec.id, anchors.norm_rel(rec.path)})
    print(f"retired {rec.id}; commit the deletion and {tombstones_mod.TOMBSTONES_PATH} "
          f"(git rm {shlex.quote(tomb.path)})")
    # Only a live record was rendered: `reg render` skips the hidden dispositions.
    if st.config.render_targets and live:
        print("run `reg render` (or let the pre-commit fixer) drop its rendered rule")
    return EXIT_OK


# ---------------------------------------------------------------------------
# renumber
# ---------------------------------------------------------------------------

def cmd_renumber(args) -> int:
    """Move one record to a free number; see reglib/renumber.py for what follows it."""
    # `--collisions` allocates (renumber.py:449), so it takes the same lock as
    # `reg new`. A repair racing an allocation is the one case where this would
    # hand the loser a number the repair had just taken.
    with store_mod.allocation_lock(args.root):
        return _cmd_renumber_locked(args)


def _cmd_renumber_locked(args) -> int:
    st = _open_store(args)
    if args.collisions:
        # Not argparse's job: `path` and `number` are positionals, which no
        # mutually-exclusive group can hold. A run that silently ignored them
        # would move a record the operator did not name, to a number they did.
        if args.path is not None or args.number is not None:
            return _die("renumber: --collisions takes no path or number", EXIT_USAGE)
        groups = renumber_mod.collisions(st, args.rewrite, dry_run=args.dry_run)
        # Same shape as `reg new`, same reason: the allocation is advisory, so
        # a ref scan that could not run says so once, on stderr, without
        # failing the repair.
        if st.config.allocate_from == "refs":
            for line in st.ref_notices():
                print(f"reg renumber: {line}", file=sys.stderr)
        if not groups:
            print("renumber: no colliding numbers")
            return EXIT_OK
        for g in groups:
            print(f"{g.number:04d}: keep {g.survivor} ({g.why})")
            for loser, new_id in g.planned:
                print(f"  move {loser} -> {new_id}")
            for rep in g.reports:
                print(f"  moved {rep.old_path} -> {rep.new_path}")
                for path, count in rep.rewritten:
                    print(f"    rewrote {count} in {path}")
                for path, line_no, text in rep.mentions:
                    print(f"    unresolved: {path}:{line_no} {text}")
            for rel in g.unreadable:
                print(f"  cannot move {rel}: its id line is unreadable; "
                      f"fix the file, then rerun")
            for rel, reason in g.failed:
                print(f"  cannot move {rel}: {reason}")
        if not args.dry_run:
            print("Run: reg lint && reg render" if st.config.render_targets else "Run: reg lint")
        # An INCOMPLETE repair must not read as success. A caller that chains
        # `reg renumber --collisions && git commit` would otherwise commit a
        # tree that still holds one number twice -- the exact state this
        # command was run to clear.
        if any(g.failed or g.unreadable for g in groups):
            return EXIT_FINDINGS
        return EXIT_OK
    if args.path is None or args.number is None:
        return _die("renumber: give <path> <number>, or --collisions", EXIT_USAGE)
    # `--dry-run` has no meaning for the single-record form, and SILENTLY
    # ignoring it moved the record the operator was asking about. Refused for
    # the same reason the path/number combination above is.
    if args.dry_run:
        return _die("renumber: --dry-run only applies to --collisions", EXIT_USAGE)
    try:
        report = renumber_mod.renumber(st, args.path, args.number, args.rewrite)
    except renumber_mod.RenumberError as exc:
        return _die(f"renumber: {exc}", EXIT_USAGE)
    print(f"{report.old_id} -> {report.new_id}")
    print(f"  moved: {report.old_path} -> {report.new_path}")
    if report.ambiguous:
        print(f"  {report.old_id} is held by more than one record: only the named file was "
              f"changed. Attribute each citation below by hand.")
    for path, count in report.rewritten:
        print(f"  rewrote {count} in {path}")
    for path, line_no, text in report.mentions:
        print(f"  mentions {report.old_id}, not rewritten: {path}:{line_no}: {text}")
    if report.rendered:
        print(f"  {report.rendered} rendered rules file(s) skipped; run: reg render")
    # The closer names the second command only when this repository actually
    # renders: a pointer to a step that is a no-op here would be noise, and a
    # missing one leaves the rendered files stale against a record that moved.
    print("Run: reg lint && reg render" if st.config.render_targets else "Run: reg lint")
    return EXIT_OK


# ---------------------------------------------------------------------------
# completion -- generated from the parser, so it cannot drift from it
# ---------------------------------------------------------------------------

#: Positionals by argparse dest: record ids come from the registry itself
#: (`reg query --ids`), paths from the filesystem. Anything else completes
#: nothing rather than offering filenames where a number or a tool name goes.
_COMPLETE_IDS = ("id", "ids")
_COMPLETE_FILES = ("path", "paths", "old", "new", "dir", "file", "affects")


def _completion_script(parser, shell: str) -> str:
    """A bash completion function for `reg`, built by walking `parser`.

    Written out rather than hand-kept: a flag added to the parser is in the
    next `reg completion` output with no second edit, which is the whole
    reason to generate it. zsh gets the same function through bashcompinit.
    """
    import argparse
    import shlex

    kinds = sorted(record_mod.KINDS) + sorted(k.prefix for k in record_mod.KINDS.values())
    value_words = {"--kind": kinds, "--disposition": sorted(_all_dispositions())}
    top_opts: list[str] = []
    cases: list[str] = []

    def q(words) -> str:
        return shlex.quote(" ".join(words))

    def emit(path: str, sp) -> None:
        opts, prev_cases, positional = [], [], ""
        for a in sp._actions:
            if isinstance(a, argparse._SubParsersAction):
                return
            if a.option_strings:
                opts.extend(a.option_strings)
                if a.nargs == 0:
                    continue
                pats = "|".join(a.option_strings)
                if a.choices:
                    words = [str(c) for c in a.choices]
                elif a.option_strings[-1] in value_words:
                    words = value_words[a.option_strings[-1]]
                elif a.dest in _COMPLETE_FILES:
                    prev_cases.append(f'            {pats}) COMPREPLY=($(compgen -f -- "$cur")); return ;;')
                    continue
                else:
                    # A value nobody can list (a title, a date): offer nothing,
                    # never the flag list, which would read as a suggestion.
                    prev_cases.append(f"            {pats}) return ;;")
                    continue
                prev_cases.append(f'            {pats}) COMPREPLY=($(compgen -W {q(words)} -- "$cur")); return ;;')
            elif not positional:
                if a.dest in _COMPLETE_IDS:
                    positional = 'COMPREPLY=($(compgen -W "$(_reg_ids)" -- "$cur"))'
                elif a.dest in _COMPLETE_FILES:
                    positional = 'COMPREPLY=($(compgen -f -- "$cur"))'
        body = ["        case \"$prev\" in", *prev_cases, "        esac"] if prev_cases else []
        body.append(f'        if [[ "$cur" == -* ]]; then COMPREPLY=($(compgen -W {q(opts)} -- "$cur")); return; fi')
        if positional:
            body.append(f"        {positional}")
        cases.append(f'    "{path}")\n' + "\n".join(body) + "\n        ;;")

    def walk(p, prefix: str) -> None:
        for a in p._actions:
            if isinstance(a, argparse._SubParsersAction):
                names = sorted(a.choices)
                cases.append(f'    "{prefix}")\n        COMPREPLY=($(compgen -W {q(names + (top_opts if not prefix else []))} -- "$cur"))\n        ;;')
                for name, sp in a.choices.items():
                    child = f"{prefix} {name}".strip()
                    if any(isinstance(x, argparse._SubParsersAction) for x in sp._actions):
                        walk(sp, child)
                    else:
                        emit(child, sp)
            elif a.option_strings and not prefix:
                top_opts.extend(a.option_strings)

    walk(parser, "")
    groups = {name for a in parser._actions if isinstance(a, argparse._SubParsersAction)
              for name, sp in a.choices.items()
              if any(isinstance(x, argparse._SubParsersAction) for x in sp._actions)}
    script = f"""# reg shell completion, generated by `reg completion {shell}` from reg {__version__}.
# Regenerate after upgrading reg; it lists exactly the flags that release has.
_reg_ids() {{
    command reg query --ids 2>/dev/null
}}
_reg() {{
    local cur="${{COMP_WORDS[COMP_CWORD]}}" prev="${{COMP_WORDS[COMP_CWORD-1]}}"
    local path="" w i skip=0
    for ((i = 1; i < COMP_CWORD; i++)); do
        w="${{COMP_WORDS[i]}}"
        if ((skip)); then skip=0; continue; fi
        case "$w" in
            --root) skip=1 ;;
            -*) ;;
            *)
                if [[ -z "$path" ]]; then path="$w"
                elif [[ " {' '.join(sorted(groups))} " == *" $path "* ]]; then path="$path $w"; break
                else break
                fi ;;
        esac
    done
    [[ "$prev" == --root ]] && {{ COMPREPLY=($(compgen -d -- "$cur")); return; }}
    case "$path" in
{chr(10).join(cases)}
    esac
}}
complete -F _reg reg
"""
    if shell == "zsh":
        # bashcompinit defines `complete` on top of compdef, so compinit has to
        # be loaded first. Only when it is not: a .zshrc that already ran it
        # (every framework does) must not pay for, or be prompted by, a second.
        script = ("(( $+functions[compdef] )) || { autoload -U compinit && compinit; }\n"
                  "autoload -U +X bashcompinit && bashcompinit\n" + script)
    return script


def cmd_completion(args) -> int:
    print(_completion_script(build_parser(), args.shell), end="")
    return EXIT_OK


# ---------------------------------------------------------------------------
# setup -- agent integrations from what reg ships (TODO-0488)
# ---------------------------------------------------------------------------

def cmd_setup_claude(args) -> int:
    """Link the hook and the skills under Claude's config dir and wire
    settings.json; see reglib/setup.py for the ownership rules (ADR-0491)."""
    from reglib import setup as setup_mod
    cfg = os.path.abspath(args.config_dir or setup_mod.config_dir())
    # The CLI that is running, as it was invoked: reg.py in a checkout, the
    # console script in a uv tool or pipx install. Not realpath'd, so the
    # command names the path the user installed rather than a store behind it.
    reg_path = _INVOKED
    plan = setup_mod.plan_claude(reg_path, cfg, args.force, args.mod)
    return _apply_setup(plan, args, "claude", cfg,
                        " A new Claude Code session picks the hook up.")


def cmd_setup_codex(args) -> int:
    """Link the hook and wire Codex's hooks.json, by `reg setup claude`'s rules
    (ADR-0504)."""
    from reglib import setup as setup_mod
    cfg = os.path.abspath(args.config_dir or setup_mod.codex_config_dir())
    reg_path = _INVOKED
    plan = setup_mod.plan_codex(reg_path, cfg, args.force)
    # Codex runs a hook only once it is trusted, against a hash of its entry, and
    # skips an untrusted one without a word in a non-interactive run. So a run
    # that wrote the entries says so; one that changed nothing has nothing new to
    # trust.
    wired = any(verb == "wired" for verb, _, _ in plan.steps)
    note = (" Codex runs the hook only once you trust it: start codex and approve it"
            " in /hooks.") if wired else ""
    return _apply_setup(plan, args, "codex", cfg, note)


def cmd_setup_agy(args) -> int:
    """Link the hook and add reg's named hook to agy's hooks.json, by `reg setup
    claude`'s rules (ADR-0564)."""
    from reglib import setup as setup_mod
    cfg = os.path.abspath(args.config_dir or setup_mod.agy_config_dir())
    plan = setup_mod.plan_agy(_INVOKED, cfg, args.force)
    rc = _apply_setup(plan, args, "agy", cfg, " A new agy session picks the hook up.")
    if rc == EXIT_OK:
        print("reg setup agy: agy reads skills from ~/.agents/skills; "
              "`reg setup skills ~/.agents/skills` links them there.")
    return rc


def cmd_setup_hermes(args) -> int:
    """Link reg's Hermes plugin under Hermes's home, by `reg setup claude`'s
    rules (ADR-0565). Enabling it is Hermes's own step."""
    from reglib import setup as setup_mod
    home = os.path.abspath(args.config_dir or setup_mod.hermes_home())
    plan = setup_mod.plan_hermes(home, args.force)
    rc = _apply_setup(plan, args, "hermes", home)
    if rc == EXIT_OK and not args.dry_run:
        print("reg setup hermes: Hermes loads a plugin only once it is enabled: "
              "hermes plugins enable chesterton. The skills come from the tap "
              "(hermes skills tap add telharrar/chesterton).")
    return rc


def cmd_setup_minimax(args) -> int:
    """Link the hook and wire MiniMax Code's hooks.json, by `reg setup claude`'s
    rules (ADR-0567)."""
    from reglib import setup as setup_mod
    data_dir = os.path.abspath(args.config_dir or setup_mod.minimax_data_dir())
    plan = setup_mod.plan_minimax(_INVOKED, data_dir, args.force)
    rc = _apply_setup(plan, args, "minimax", data_dir, " A new MiniMax Code session picks the hook up.")
    if rc == EXIT_OK and not args.dry_run:
        note = setup_mod.minimax_switch_note(data_dir)
        if note:
            print(f"reg setup minimax: {note}")
        print("reg setup minimax: the skills go where MiniMax Code reads skills, for example "
              "`reg setup skills ~/.agents/skills`.")
    return rc


def cmd_setup_pi(args) -> int:
    """Link reg's pi extension under pi's agent dir, by `reg setup claude`'s
    rules (ADR-0566)."""
    from reglib import setup as setup_mod
    agent_dir = os.path.abspath(args.config_dir or setup_mod.pi_agent_dir())
    plan = setup_mod.plan_pi(agent_dir, args.force)
    rc = _apply_setup(plan, args, "pi", agent_dir, " A new pi session loads the extension.")
    if rc == EXIT_OK and not args.dry_run:
        print("reg setup pi: pi reads skills from ~/.agents/skills; "
              "`reg setup skills ~/.agents/skills` links them there.")
    return rc


def cmd_setup_skills(args) -> int:
    """Link both skills into each DIR, by `reg setup claude`'s rules (ADR-0501)."""
    from reglib import setup as setup_mod
    # Absolute, and each once: `dir` and `dir/` are one directory.
    dirs = list(dict.fromkeys(os.path.abspath(d) for d in args.dirs))
    plan = setup_mod.plan_skills(dirs, args.force)
    return _apply_setup(plan, args, "skills", ", ".join(dirs))


def _apply_setup(plan, args, target: str, where: str, done_note: str = "") -> int:
    """Report a setup plan, then apply it unless it is refused or a dry run.

    A fatal problem refuses even with --force; a conflict refuses without it.
    Either way nothing is written (ADR-0491).
    """
    for path, why in plan.fatal:
        print(f"reg setup: {path}: {why}", file=sys.stderr)
    if plan.fatal:
        return EXIT_FINDINGS
    if plan.conflicts and not args.force:
        for path, why in plan.conflicts:
            print(f"reg setup: {path}: {why}", file=sys.stderr)
        print(f"reg setup: {len(plan.conflicts)} conflict(s); nothing was written. "
              "Resolve them, or re-run with --force to move yours aside.", file=sys.stderr)
        return EXIT_FINDINGS
    prefix = "would be " if args.dry_run else ""
    for verb, path, detail in plan.steps:
        print(f"  {prefix + verb:<18} {path} {detail}")
    if args.dry_run:
        print(f"reg setup {target}: {plan.changes()} change(s) planned in {where}; "
              "nothing written (--dry-run)")
        return EXIT_OK
    try:
        plan.apply()
    except OSError as exc:
        return _die(f"setup: {exc}")
    if plan.changes():
        print(f"reg setup {target}: {plan.changes()} change(s) in {where}.{done_note}")
    else:
        print(f"reg setup {target}: everything unchanged in {where}")
    return EXIT_OK


# ---------------------------------------------------------------------------
# pre-commit -- the shipped hooks, run by this reg (ADR-0502)
# ---------------------------------------------------------------------------

def cmd_pre_commit(args) -> int:
    """Run hooks/pre-commit-reg-<hook>.sh with this reg as its CLI.

    A repository with reg installed can then gate with `language: system` and
    `entry: reg pre-commit lint`, rather than pinning a `rev:` of this
    repository beside the reg it installed. The hook's own logic -- render as a
    fixer, lint plus `render --check`, scan never blocking -- stays in the one
    script; this only chooses its CLI.

    REG_BIN is set to the reg that was invoked, overriding one already in the
    environment: running `reg pre-commit` is the explicit choice of CLI, and a
    stale REG_BIN honoured instead would make the lint hook refuse.
    """
    import subprocess
    script = os.path.join(shipped.shipped_dir("hooks"), f"pre-commit-reg-{args.hook}.sh")
    if not os.path.isfile(script):
        return _die(f"pre-commit: {script} does not exist; this reg does not ship its hooks")
    env = dict(os.environ, REG_BIN=_INVOKED)
    # stdout first: the hook writes after it, and this process printed nothing.
    sys.stdout.flush()
    return subprocess.run(["bash", script, *args.files], env=env, check=False).returncode


# ---------------------------------------------------------------------------
# reanchor -- anchors follow a rename (TODO-0326)
# ---------------------------------------------------------------------------

def _reanchor():
    """reglib/reanchor.py, imported on first use: only this command and a lint run
    that already found a dangling glob reach it, and it is the one path that
    starts git on every call."""
    from reglib import reanchor
    return reanchor


def cmd_reanchor(args) -> int:
    """Rewrite the anchors a rename broke; see reglib/reanchor.py for the rules."""
    ra = _reanchor()
    st = _open_store(args)
    tree_files = list(anchors.iter_repo_files(st.root, st.config.skip_dirs, for_scan=False))
    if (args.old is None) != (args.new is None):
        return _die("reanchor: give both OLD and NEW, or neither to read git's renames",
                    EXIT_USAGE)
    if args.old is not None:
        # A ref only means something to git's detection; accepting it here would
        # let the operator believe the pair was checked against it.
        if args.ref is not None:
            return _die("reanchor: --ref reads git's renames; it does not apply to OLD NEW",
                        EXIT_USAGE)
        try:
            pairs = ra.explicit_renames(st.root, args.old, args.new, tree_files)
        except ra.ReanchorError as exc:
            return _die(f"reanchor: {exc}", EXIT_USAGE)
        source = f"{args.old} -> {args.new}"
    else:
        ref = args.ref or "HEAD"
        pairs = ra.git_renames(st.root, ref)
        if pairs is None:
            return _die(f"reanchor: git could not list renames against {ref} (no git, not a "
                        f"work tree, or an unknown ref); name the rename instead: "
                        f"reg reanchor OLD NEW", EXIT_USAGE)
        source = f"git diff -M {ref}"
    the_plan = ra.plan(st, pairs, source, tree_files)
    n = len(the_plan.renames)
    print(f"{n} rename(s) from {source}")
    if n == 0 and args.old is None:
        # The one reason git sees nothing that the operator can fix in a second.
        print("  git pairs a rename only when the new path is tracked: git add it, "
              "or run reg reanchor OLD NEW")
    for c in the_plan.changes:
        print(f"  {c.rec_id}  {c.field}: {c.old} -> {c.new}")
    for _path, rid, fld, value, why in the_plan.unresolved:
        print(f"  unresolved: {rid}  {fld}: {value} -- {why}")
    for _path, rid, glob, old, new in the_plan.lost:
        print(f"  no longer covers: {rid}  {glob} matched {old}, not {new}")
    for path, line_no, text in the_plan.mentions:
        print(f"  names a renamed path, not rewritten: {path}:{line_no}: {text}")
    if not the_plan.changes:
        print("nothing to rewrite")
    elif args.dry_run:
        print(f"dry run: {len(the_plan.changes)} change(s), nothing written")
    else:
        try:
            written = ra.apply(st, the_plan)
        except ra.ReanchorError as exc:
            return _die(f"reanchor: {exc}", EXIT_FINDINGS)
        print(f"rewrote {len(the_plan.changes)} anchor(s) in {len(written)} record(s)")
        print("Run: reg lint && reg render" if st.config.render_targets else "Run: reg lint")
    # An incomplete repair must not read as success, as with renumber: the
    # unresolved anchors are exactly the ones lint will still block on.
    return EXIT_FINDINGS if the_plan.unresolved else EXIT_OK


# ---------------------------------------------------------------------------
# import -- an existing docs/adr/ becomes a registry
# ---------------------------------------------------------------------------

def cmd_import(args) -> int:
    """Read a foreign ADR directory into records; --dry-run prints the table only."""
    # `importer.write` allocates (importer.py:278). Held even for `--dry-run`:
    # the table it prints is an allocation plan, and one computed against a
    # tree another process is writing into is a plan that is already wrong.
    with store_mod.allocation_lock(args.root):
        return _cmd_import_locked(args)


def _cmd_import_locked(args) -> int:
    from reglib import importer as importer_mod
    st = _open_store(args)
    fmt = args.format
    if fmt != "auto" and fmt not in importer_mod.FORMATS:
        return _die(f"import: --format must be auto or one of {', '.join(importer_mod.FORMATS)}", EXIT_USAGE)
    src = anchors.repo_rel(st.root, args.dir)
    if src is None or not os.path.isdir(os.path.join(st.root, src)):
        return _die(f"import: {args.dir}: not a directory in this repository", EXIT_USAGE)
    plans = importer_mod.plan(st, src, fmt, force=args.force)
    for p in plans:
        if p.skipped_reason:
            print(f"{os.path.basename(p.src)}: skipped ({p.skipped_reason})")
            continue
        anch = ", ".join(p.anchors) if p.anchors else "-"
        tail = f"  renumbered from {p.legacy_number:04d}" if p.legacy_number is not None else ""
        print(f"{os.path.basename(p.src)} -> {p.dst}  {p.id}  {p.disposition}  {p.fmt}  anchors: {anch}{tail}")
    # Counted as well as listed, because the lines above are one per file and
    # the number is what says "this run did nothing on purpose". A re-run over
    # sources left in place used to import every one of them a SECOND time,
    # under new numbers, and report it as a successful import.
    again = sum(1 for p in plans
                if (p.skipped_reason or "").startswith("already imported as"))
    if again:
        print(f"{again} source(s) already imported; --force imports them again")
    # Named BEFORE the write, and in `--dry-run` too: a number two source files
    # both spell cannot be remapped (importer.renumber_table says why), so every
    # citation of it in prose, code or another repository stays pointing at an id
    # that now names nothing. Silence here would hand the operator a green import
    # and a `dangling-reference` they had no warning about.
    for old, count in sorted(importer_mod.duplicate_numbers(plans).items()):
        print(f"unresolved: {record_mod.format_id('decision', old)} is held by {count} "
              "source files; rewrite its citations by hand")
    # A replacement this run cannot identify is written WITHOUT superseded_by
    # (importer._resolve_number says why), so lint will name the record.
    # Said here as well, in --dry-run too, so the operator learns which source
    # and which number before the gate does.
    for p in plans:
        n = p.parsed.superseded_unresolved if p.parsed is not None else None
        if n is not None and not p.skipped_reason:
            print(f"unresolved: {os.path.basename(p.src)} says superseded by "
                  f"{record_mod.format_id('decision', n)}, which is not in this import; "
                  f"set superseded_by on {p.id} by hand")
    # The same unknown, in prose: a citation of a number this run cannot place
    # is written as a backticked specimen rather than left to resolve to
    # whatever record holds that number here, where lint could never see it
    # (TODO-0441). Named per citation, in --dry-run too.
    for p in plans:
        if p.parsed is None or p.skipped_reason:
            continue
        for n in p.parsed.unresolved_refs:
            cid = record_mod.format_id("decision", n)
            print(f"unresolved: {os.path.basename(p.src)} cites {cid}, which is not in this "
                  f"import; left as `{cid}` in {p.id} -- rewrite it by hand")
    if args.dry_run:
        print(f"{sum(1 for p in plans if not p.skipped_reason)} record(s) would be written; nothing was")
        return EXIT_OK
    written, grandfathered = importer_mod.write(st, plans, remove_source=args.remove_source)
    if grandfathered:
        print(f"grandfathered {len(grandfathered)} over-budget field(s) into "
              f"{budget_mod.BASELINE_PATH}: imported prose must not block the adoption commit")
    print(f"{len(written)} record(s) written; run: reg query --imported, then anchor and falsify each "
          f"and remove `imported:`")
    return EXIT_OK


# ---------------------------------------------------------------------------
# compact -- the mechanical half of the prose-budget ratchet
# ---------------------------------------------------------------------------

def cmd_compact(args) -> int:
    """Worklist of over-budget fields; --apply does the mechanical first-sentence split."""
    # Imported here rather than at module scope because this is the only caller:
    # `reg hook` and `reg query` are on the latency-sensitive path and pay for
    # every top-level import, and nothing else in the tool needs the split.
    from reglib import compact as compact_mod
    if not args.ids and not args.all:
        return _die("compact: name record ids, or pass --all", EXIT_USAGE)
    # Mutually exclusive, and this is a safety refusal rather than tidiness:
    # `plan` ignores `ids` ENTIRELY when `--all` is set, so the combination
    # validated the named id and then rewrote every over-budget field in the
    # repository -- 111 of them here, irreversibly, for an operator who named
    # one. argparse cannot express it (positionals are not in a mutex group).
    if args.ids and args.all:
        return _die("compact: name record ids, or pass --all, not both", EXIT_USAGE)
    st = _open_store(args)
    # A mistyped id must not get a confident empty answer. `plan` filters the
    # over-budget list by the ids that RESOLVED, so an unknown one simply
    # matches nothing and the run reports "nothing over budget" -- which reads
    # as "that record is fine" for a record that does not exist. Checked here
    # rather than in `plan`, which has no way to say which token was wrong.
    missing = [tok for tok in args.ids if not st.get(tok)]
    if missing:
        return _die(f"compact: no record {', '.join(missing)}", EXIT_USAGE)

    def _unreadable(exc) -> int:
        # `show` words it the same way. The operator's next move is to repair
        # that one record, so name it rather than raising a traceback -- and
        # `plan` reads bodies too, so both paths arrive here.
        rid = next((r.id for r in st.records if r.path == exc.path), exc.path)
        return _die(f"compact: cannot read the body of {rid}: {exc}")

    try:
        items = compact_mod.plan(st, None if args.all else args.ids)
    except record_mod.BodyUnreadable as exc:
        return _unreadable(exc)
    if not items:
        print("compact: nothing over budget")
        return EXIT_OK
    for it in items:
        if it.applicable:
            print(f'{it.rec.id} {it.field} {it.length}/{it.budget} -> "{it.keep}"')
        else:
            # The sentence comes from `_why_not`, which is the only place that
            # knows WHICH refusal fired; guessing it back from the length here
            # would report a rewritten-since record as an unsplittable one.
            print(f"{it.rec.id} {it.field}: {it.reason_not_applicable}")
    # The default is REPORT, and the closer says why: the mechanical split always
    # leaves the record lint-clean, but a field is the short form a reader acts
    # on, and a first sentence chosen by a regex is rarely that. Making --apply
    # explicit keeps the hand-written rewrite the obvious first move.
    if not args.apply:
        print(f"{sum(1 for i in items if i.applicable)} applicable; run with --apply, or rewrite "
              f"the fields by hand (preferred: the field is the short form a reader acts on)")
        return EXIT_OK
    # A body that could not be read must not be rewritten from a body nobody
    # could see -- record.BodyUnreadable says so where it is defined. The record
    # that raises is untouched (`apply` reads a body before it edits a field or
    # writes the file), but records earlier in the same run stay rewritten,
    # which is why the message names the one record to repair rather than
    # claiming the run did nothing.
    try:
        written = compact_mod.apply(st, items)
    except record_mod.BodyUnreadable as exc:
        return _unreadable(exc)
    for path in written:
        print(f"rewrote {path}")
    # Re-opened from disk, not reused: `apply` mutated records in memory and the
    # question this answers is what the FILES now say. Markers are skipped
    # because a marker scan walks the whole tree to answer a question no rewrite
    # here can have changed.
    st = _open_store(args)
    findings = [f for f in lint_mod.lint(st, check_markers=False)
                if f.path in set(written)]
    for f in findings:
        print(f.format())
    return EXIT_FINDINGS if any(f.severity == lint_mod.ERROR for f in findings) else EXIT_OK


# ---------------------------------------------------------------------------
# render
# ---------------------------------------------------------------------------

def cmd_render(args) -> int:
    """Compile live records into harness rules files; --check only reports."""
    st = _open_store(args)
    # A render_define entry that could not be read was ignored; say so here,
    # where it costs a target, as `reg new` and `reg scan` report theirs.
    for note in st.config.notes:
        print(f"reg render: {note}", file=sys.stderr)
    targets = args.target or st.config.render_targets
    known = render_mod.targets_for(st.config)
    unknown = [t for t in targets if t not in known]
    if unknown:
        return _die(f"render: unknown target(s) {', '.join(unknown)}; "
                    f"choose from {', '.join(known)} (render_define in .reg/config "
                    f"declares more)", EXIT_USAGE)
    if not targets:
        print("render: no render_targets configured in .reg/config and no --target given; "
              "nothing to do")
        return EXIT_OK
    cap = st.config.hook_field_cap
    try:
        wanted = render_mod.plan(
            st, targets, lambda r: _render_record(r, compact=True, field_cap=cap))
    except render_mod.BlockError as exc:
        return _die(f"render: {exc}")
    # Per rule, and only brace groups count: Claude Code uses a pattern that
    # would overrun a rule's budget UNEXPANDED, so its braces match nothing and
    # the rule quietly stops firing. Named, because a quiet rule is the failure.
    for rel, n in render_mod.over_pattern_budget(wanted):
        print(f"render: warning: {rel} expands to {n} paths patterns; Claude Code "
              f"caps one rule at {render_mod.CLAUDE_PATTERN_BUDGET} and would stop "
              f"matching it", file=sys.stderr)
    d = render_mod.diff(args.root, wanted, targets, st.config)
    if args.check:
        for rel in d.stale:
            print(f"stale: {rel}")
        for rel in d.missing:
            print(f"missing: {rel}")
        for rel in d.orphans:
            print(f"orphan: {rel}")
        if d.clean:
            print(f"render: {', '.join(targets)} up to date ({d.ok} file(s))")
            return EXIT_OK
        print("render: out of date; run `reg render` and commit the result")
        return EXIT_FINDINGS
    render_mod.apply(args.root, wanted, d)
    print(f"render: wrote {len(d.stale) + len(d.missing)} file(s), removed {len(d.orphans)} "
          f"orphan(s), {d.ok} unchanged, for {', '.join(targets)}")
    return EXIT_OK


# ---------------------------------------------------------------------------
# tool -- external command-line contracts
# ---------------------------------------------------------------------------

def cmd_tool_add(args) -> int:
    tools_mod = _tools()
    root = args.root

    names = list(args.names)
    if names == ["-"]:
        names = [ln.strip() for ln in sys.stdin.read().splitlines() if ln.strip()]

    bad = [n for n in names if not tools_mod.is_valid_name(n)]
    if bad:
        # Validated at write as at read (ADR-0457).
        return _die("not a tool name: " + ", ".join(repr(b) for b in bad), EXIT_USAGE)

    # `None` means the flag was ABSENT, anything else ("" included) that it was
    # typed: only typed columns of a declared tool are updated (ADR-0458). Hence
    # no argparse default on `--version-cmd`.
    given = [f for f, passed in (
        ("location", args.location is not None),
        ("version_cmd", args.version_cmd is not None),
        ("subcommands", bool(args.sub)),
        ("version_re", args.version_re is not None),
        ("help_cmd", args.help_cmd is not None),
        ("note", args.note is not None),
    ) if passed]

    help_cmd = args.help_cmd or ""
    if not tools_mod.is_valid_help_cmd(help_cmd):
        # Validated at write as at read (ADR-0457); the shape rule is ADR-0459.
        return _die(f"--help-cmd {help_cmd!r} is not a help spelling; it is an "
                    f"argv fragment such as '--help all', '-h full' or 'help'",
                    EXIT_USAGE)
    location = args.location or "any"
    if not tools_mod.is_valid_location(location):
        # Validated at write as at read (ADR-0457); the grammar is ADR-0496.
        return _die(f"--location {location!r} is not a location; it is 'any' "
                    f"(PATH), 'conda:<env>' or 'repo:<dir inside the repository>'",
                    EXIT_USAGE)
    if args.version_cmd is not None and not tools_mod.is_valid_version_cmd(args.version_cmd):
        # A typed source, or arguments to the tool; never shell (ADR-0497).
        return _die(f"--version-cmd {args.version_cmd!r} names no version source "
                    f"reg knows; the sources are 'conda-pkg:<package>' and "
                    f"'git-rev:<dir inside the repository>'", EXIT_USAGE)

    specs = [
        tools_mod.ToolSpec(
            name=n,
            location=location,
            version_cmd=args.version_cmd if args.version_cmd is not None else "--version",
            subcommands=tuple(s for s in args.sub if s),
            version_re=args.version_re or "",
            help_cmd=help_cmd,
            note=args.note or "",
        )
        for n in names
    ]
    added, present, changes, errors = tools_mod.add_tools(root, specs, given)
    if errors:
        # Nothing was written: rewriting over an unparsed line deletes it (ADR-0457).
        for msg in errors:
            print(f"reg: {msg}", file=sys.stderr)
        return _die(f"{tools_mod.TOOLS_PATH} left unchanged; fix the line(s) above")
    if not args.quiet:
        updated = f", {len(changes)} field(s) updated" if changes else ""
        print(f"reg tool add: {added} added, {present} already declared{updated}.")
        # Every altered column is named (ADR-0458).
        for line in changes:
            print(f"  {line}")
    return EXIT_OK


def cmd_tool_list(args) -> int:
    tools_mod = _tools()
    if args.field and not args.name:
        # Machine output: never a table where the caller expects one token.
        return _die("--field needs a tool NAME", EXIT_USAGE)
    root = args.root
    specs, errors = tools_mod.load_tools(root)
    for msg in errors:
        print(f"reg: {msg}", file=sys.stderr)

    if args.name:
        match = [s for s in specs if s.name == args.name]
        if not match:
            return _die(f"{args.name!r} is not declared in {tools_mod.TOOLS_PATH}")
        spec = match[0]
        if args.field:
            # Raw, for pipes.
            print(getattr(spec, args.field, "") if args.field != "subcommands"
                  else ",".join(spec.subcommands))
            return EXIT_OK
        specs = match

    if not specs:
        if not args.quiet:
            print(f"no tools declared in {tools_mod.TOOLS_PATH}")
        return EXIT_OK
    for spec in sorted(specs, key=lambda s: s.name):
        subs = f" [{', '.join(spec.subcommands)}]" if spec.subcommands else ""
        # Shown, because each changes what gets captured.
        label = tools_mod.location_label(spec)
        location = f" location:{label}" if label != "path" else ""
        # This machine's .reg/tools.local, beside what the manifest declares.
        here, here_from = tools_mod.effective_location(root, spec)
        if here_from:
            location += f" here:{here}"
        help_cmd = f" help:{spec.help_cmd}" if spec.help_cmd else ""
        note = f" -- {spec.note}" if spec.note else ""
        rest = f"{location}{subs}{help_cmd}{note}"
        # Each column brings its own leading space; a bare name gets no padding.
        print(f"{spec.name:<18}{rest}" if rest else spec.name)
    return EXIT_OK


def _warn_probe_timeout(prefix: str) -> None:
    """Render a malformed REG_PROBE_TIMEOUT, at a command that actually probes.

    tools._probe_timeout returns the problem instead of printing it, because it
    runs at module import and `reg hook` must stay silent in every failure
    mode. So it is rendered here, by the two commands that probe, `tool probe`
    and `tool capture`, and nowhere else.
    """
    tools_mod = _tools()
    if tools_mod.PROBE_TIMEOUT_PROBLEM:
        print(f"{prefix}: {tools_mod.PROBE_TIMEOUT_PROBLEM}", file=sys.stderr)


def _spec_for(root: str, name: str) -> tuple["tools_mod.ToolSpec", list[str]]:
    """The declared spec for `name`, or a default one, PLUS load_tools' errors.

    An undeclared tool is legitimate (it is how you decide whether to declare
    it). The errors are returned so no caller can drop them; every caller
    prints them (ADR-0473).
    """
    tools_mod = _tools()
    specs, errors = tools_mod.load_tools(root)
    for spec in specs:
        if spec.name == name:
            return spec, errors
    return tools_mod.ToolSpec(name=name), errors


def cmd_tool_probe(args) -> int:
    tools_mod = _tools()
    root = args.root
    _warn_probe_timeout("reg tool probe")
    spec, errors = _spec_for(root, args.name)
    for msg in errors:
        print(f"reg: {msg}", file=sys.stderr)
    version, _raw, cause = tools_mod.probe_version(spec, root)
    if version is None:
        return _die(f"{args.name}: {cause}")
    print(version)
    return EXIT_OK


def cmd_tool_capture(args) -> int:
    tools_mod = _tools()
    root = args.root
    _warn_probe_timeout("reg tool capture")

    bad = [n for n in args.names if not tools_mod.is_valid_name(n)]
    if bad:
        # The name becomes a path under docs/help/; one the manifest could not
        # hold may not name a directory either.
        return _die("not a tool name: " + ", ".join(repr(b) for b in bad), EXIT_USAGE)

    specs, errors = tools_mod.load_tools(root)
    for msg in errors:
        print(f"reg: {msg}", file=sys.stderr)

    if args.names:
        wanted = set(args.names)
        chosen = [s for s in specs if s.name in wanted]
        # An undeclared tool may be captured, to evaluate it before declaring.
        chosen += [tools_mod.ToolSpec(name=n) for n in wanted
                   if not any(s.name == n for s in specs)]
    elif args.all:
        chosen = specs
    else:
        # Running every declared binary has to be asked for.
        return _die("name a tool, or pass --all", EXIT_USAGE)

    failures = 0
    for spec in sorted(chosen, key=lambda s: s.name):
        version, written, cause = tools_mod.capture(root, spec, force=args.force)
        if cause == "already-captured":
            if not args.quiet:
                print(f"  ok      {spec.name} {version} (already captured)")
            continue
        if cause == "not-installed":
            # Not a failure: the manifest is shared by machines that lack some tools.
            if not args.quiet:
                print(f"  skip    {spec.name}: not installed here")
            continue
        if cause.startswith("location-missing:"):
            # The same, for a location this machine does not have: the declared
            # one, or the one its .reg/tools.local gives.
            if not args.quiet:
                print(f"  skip    {spec.name}: {cause.partition(':')[2]} is not here")
            continue
        if cause.startswith("too-large:"):
            print(f"  FAILED  {spec.name}: {cause} (cap is "
                  f"{tools_mod.CAPTURE_MAX_BYTES} bytes; declare the "
                  "subcommands with --sub and capture them separately)",
                  file=sys.stderr)
            failures += 1
            continue
        if cause:
            print(f"  FAILED  {spec.name}: {cause}", file=sys.stderr)
            failures += 1
            continue
        if not args.quiet:
            print(f"  ok      {spec.name} {version} -> {len(written)} file(s)")
    return EXIT_FINDINGS if failures else EXIT_OK


def cmd_tool_show(args) -> int:
    """Where a tool's captured help lives, and HOW it was taken.

    The argv lines are the load-bearing half: they alone tell a capture taken
    under a declared `help_cmd` from one taken under `--help`, which is why
    changing `help_cmd` does not recapture. Exits non-zero when the meta cannot
    be parsed or records no argv, rather than answer "how was this taken?"
    with silence.
    """
    tools_mod = _tools()
    root = args.root
    if not tools_mod.is_valid_name(args.name):
        return _die(f"not a tool name: {args.name!r}", EXIT_USAGE)
    spec, errors = _spec_for(root, args.name)
    for msg in errors:
        print(f"reg: {msg}", file=sys.stderr)

    version = tools_mod.newest_capture(root, args.name)
    if not version:
        return _die(f"{args.name}: nothing captured under "
                    f"{tools_mod.HELP_ROOT}/{args.name}/ -- run: "
                    f"reg tool capture {args.name}")

    base = f"{tools_mod.HELP_ROOT}/{args.name}/{version}"
    declared = f"  help_cmd {spec.help_cmd}" if spec.help_cmd else ""
    print(f"{args.name} {version}  {base}/{declared}")

    meta_path = os.path.join(root, base, tools_mod.META_NAME)
    code = EXIT_OK
    try:
        meta, _body = frontmatter.parse_file(meta_path)
    except (OSError, UnicodeDecodeError, frontmatter.FrontmatterError) as exc:
        # UnicodeDecodeError is a ValueError, not a FrontmatterError: listed.
        print(f"reg: {base}/{tools_mod.META_NAME}: {exc}", file=sys.stderr)
        meta, code = {}, EXIT_FINDINGS
    else:
        captured = meta.get("captured", "")
        host = meta.get("host", "")
        if captured or host:
            print(f"  captured {captured} on {host}".rstrip())
        # Absent from a meta written before ADR-0496, and then not printed.
        if meta.get("location"):
            from_ = f"  (from {meta['location_from']})" if meta.get("location_from") else ""
            print(f"  location {meta['location']}{from_}")
        if meta.get("version_source"):
            print(f"  version  from {meta['version_source']}")
        argv = meta.get("argv", [])
        # A one-item list comes back from the header subset as a scalar string;
        # iterated as-is it would print one character per line.
        argv_lines = [argv] if isinstance(argv, str) else list(argv)
        if not argv_lines:
            # Every capture reg writes records an argv: this meta was
            # hand-written or truncated.
            print(f"reg: {base}/{tools_mod.META_NAME}: no argv recorded, so "
                  f"this capture cannot say how it was taken", file=sys.stderr)
            code = EXIT_FINDINGS
        for line in argv_lines:
            print(f"  argv     {line}")

    try:
        for filename in sorted(os.listdir(os.path.join(root, base))):
            if filename.endswith(".txt"):
                print(f"  file     {base}/{filename}")
    except OSError as exc:
        print(f"reg: {base}: {exc}", file=sys.stderr)
        code = EXIT_FINDINGS
    return code


# ---------------------------------------------------------------------------
# shared: turning what the caller typed into files to inspect
# ---------------------------------------------------------------------------

def _is_capture_path(rel: str) -> bool:
    """True for anything under the capture tree, which no pass may read as code.

    A captured help text routinely quotes an example invocation -- two spaces
    then a name reads as command position exactly like real code -- so a tool's
    own answers would be checked against themselves (`tool flags`) or proposed
    as undeclared commands (`tool discover`). Every finding that produces is an
    artefact of the reader, not of the tree.
    """
    # `anchors`, not `tools`: this is a path test, and it is on the path of
    # `reg scan` -- a command a repo with no manifest runs. Reaching for the
    # constant through the tool subsystem would import 1500 lines to compare a
    # string, and would put `scan` back inside the blast radius of a defect in
    # a subsystem it does not use.
    return rel == anchors.HELP_ROOT or rel.startswith(
        anchors.HELP_ROOT.rstrip("/") + "/")


def _outside_reason(root: str, given: str) -> str:
    """Why `repo_rel` refused this path, in the words the reader can act on.

    Two different facts share one outcome. `/etc/hostname` is not in the tree
    by any reading. `src/out.sh`, an in-tree symlink pointing out of the tree,
    IS in the tree as a name -- `ls` finds it, git tracks it -- and is refused
    only because `repo_rel` canonicalises (ADR-0234). Saying "not in this
    repository" about the second is false on its face, and the reader spends
    the next minute looking for a typo in a path they can see.

    The test is LEXICAL on both halves: no `realpath` anywhere, because
    resolving is the very thing that produced the refusal. A name that is
    lexically under the root and physically outside it got there through a
    symlink -- its own, or one of its parents' -- so naming the mechanism is
    accurate without having to find which link did it.
    """
    lexical = os.path.normpath(
        given if os.path.isabs(given) else os.path.join(os.getcwd(), given))
    # `== ".."` or a `"../"` PREFIX, never `startswith("..")`: a file genuinely
    # named `..hidden` at the root is inside, and `repo_rel` draws the line in
    # exactly this place. Two spellings of one question must not disagree.
    rel = anchors.norm_rel(os.path.relpath(lexical, anchors.canonical(root)))
    inside = not (rel == ".." or rel.startswith("../"))
    return ("resolves outside this repository (symlink)" if inside
            else "not in this repository")


def _resolve_inspect_paths(root: str, paths, skip_dirs,
                           label: str = "reg", exclude=()) -> tuple[list[str], int]:
    """Normalise caller-supplied paths to repo-relative FILES, expanding directories.

    Returns ``(files, skipped)``. ``label`` names the subcommand that asked, so
    the skip line reads as the command the caller typed rather than as a
    generic `reg:` the reader has to attribute.

    A directory used to vanish in silence: both advisory passes tested
    `os.path.isfile` and moved on, so `reg tool flags scripts/`
    reported "no unknown flags in 1 file(s)" having opened nothing at all. An
    advisory check that reports clean because it never ran is worse than no
    check -- it teaches that the tree is clean -- and expanding is what every
    other CLI does with a directory argument.

    ADR-0102: skipped directories are outside EVERY registry inspection path.
    So an explicitly-named one is dropped here (`include_leaf`, because the
    argument IS the directory -- `path_is_skipped("node_modules")` is False
    without it), and the expansion goes through `iter_repo_files`, which
    applies the same set at every depth and carries the symlink and size
    guards a hand-rolled walk would quietly lose.

    A path that is neither file nor directory is still dropped -- these are
    advisory passes handed whatever a caller typed, and a missing file must not
    turn a command that never blocks into one that does -- but it is no longer
    dropped in SILENCE. Dropping quietly is how `scan a.sh` from a
    subdirectory reported "no fallback-shaped sites in 0 scanned file(s)": an
    exit 0 and a clean-looking line over a file nobody opened. The count rides
    along to the summary for the same reason, since a reader who scrolls past
    stderr still sees "1 skipped" where it matters.

    Order is preserved and duplicates are dropped, so naming a file and its
    parent reports it once. A path dropped by ADR-0102 (a skipped directory)
    is NOT reported or counted: that is policy doing its job, not a caller's
    path going unread. A path `scan_exclude` names is dropped on the same
    terms -- the config said it is not code, and pre-commit hands every
    changed file over by name, so this is the branch that has to honour it.
    """
    out: list[str] = []
    seen: set[str] = set()
    skipped = 0
    for given in paths:
        rel = anchors.repo_rel(root, given)
        if rel is None:
            print(f"{label}: skipped {given}: {_outside_reason(root, given)}",
                  file=sys.stderr)
            skipped += 1
            continue
        if anchors.path_is_skipped(rel, skip_dirs):
            continue
        full = os.path.join(root, rel)
        if os.path.isdir(full):
            if anchors.path_is_skipped(rel, skip_dirs, include_leaf=True):
                continue
            found = [anchors.norm_rel(os.path.join(rel, sub))
                     for sub in anchors.iter_repo_files(full, skip_dirs,
                                                        for_scan=True)]
        elif os.path.isfile(full):
            found = [rel]
        else:
            print(f"{label}: skipped {given}: no such file", file=sys.stderr)
            skipped += 1
            continue
        for item in found:
            if item in seen or anchors.is_scan_excluded(item, exclude):
                continue
            seen.add(item)
            out.append(item)
    return out, skipped


def _inspect_targets(root: str, given_paths, skip_dirs,
                     label: str, exclude=()) -> tuple[list[str], int]:
    """The files an inspect pass should read: ``(files, skipped)``.

    TWO SOURCES, and only one of them is a caller path. What a caller typed
    goes through `repo_rel`, which reads it from the cwd. A listing this tool
    GENERATED does not, and must not: `iter_repo_files` walks from the root and
    yields root-relative paths, so handing them to a cwd-relative reading makes
    every one of them resolve against the wrong base the moment `reg scan` is
    run from a subdirectory -- `sub/a.sh` becomes `<root>/sub/sub/a.sh`, which
    does not exist. That is the same "advisory pass reports clean over zero
    files" defect this resolver exists to kill, relocated one step; it is only
    hidden from CI because pre-commit runs from the root and hands its files
    over by name.

    So the generated branch bypasses the resolver rather than pre-joining the
    root (which is what `_hook_paths` does with ITS input). `iter_repo_files`
    has already applied the skip rules and already knows these files exist, so
    the resolver's two checks are redundant for them -- and the one thing it
    would add is canonicalisation, which would rewrite an in-tree symlink to
    its target. That last clause cannot bind TODAY: this branch walks with
    `for_scan=True`, which drops symlinks, so none reaches the resolver either
    way. It is stated as the precondition it is -- the reason not to route a
    generated listing through a cwd-relative resolver stands on the double-join
    above, and the symlink half is what would matter the day this listing
    included them. `_hook_paths` pre-joins because a payload is untrusted input
    that still needs both checks; a tree listing is not input at all.
    """
    paths = list(given_paths or [])
    if paths:
        return _resolve_inspect_paths(root, paths, skip_dirs, label, exclude)
    return ([anchors.norm_rel(rel)
             for rel in anchors.iter_repo_files(root, skip_dirs, for_scan=True)
             if not anchors.is_scan_excluded(anchors.norm_rel(rel), exclude)], 0)


# ---------------------------------------------------------------------------
# tool flags -- Class 2 over the invocations, advisory and never blocking
# ---------------------------------------------------------------------------

def _tool_flag_findings(root, specs, paths, language_config=None, added=None):
    """Returns (findings, gaps, uncaptured).

    `findings` is [(Invocation, unknown_flag, suggestion)]. `gaps` is
    [(tool, subcommand)] and `uncaptured` is [(tool, has_long_flag)], one entry
    per invocation NOT judged. Three channels, because "this flag is not in the
    help" and "nobody looked" are different facts, and the two not-checked ones
    are split by what is missing; both are fixed by capturing (ADR-0147):

    - gap: the tool has a capture, but the line names an uncaptured subcommand
      (ASMP-0108) or the governing help names no long flag. Fix: capture the
      help that governs it, with --sub for a subcommand.
    - uncaptured: the tool is declared and nothing finished is captured. Fix:
      capture it.

    Compared against the newest finished capture, never the installed version
    (ADR-0471).
    """
    import difflib
    names = [s.name for s in specs]
    if not names:
        # Three empties: every caller unpacks three, and this is the branch a
        # fresh `reg init` repo reaches.
        return [], [], []
    # After the early-out, so a repo with no declared tools never imports it.
    tools_mod = _tools()
    # Newest capture gated by is_captured (ADR-0117), shared with the hook's
    # tools block.
    versions = tools_mod.finished_captures(root, names)
    root_governed = {s.name for s in specs if s.root_governs}
    cache: dict[tuple, set | None] = {}
    out = []
    gaps = []
    uncaptured = []
    tables = language_config.languages if language_config else langset_mod.DEFAULTS
    fallback = language_config.langset if language_config else None
    for rel in paths:
        full = os.path.join(root, rel)
        try:
            with open(full, "r", encoding="utf-8") as fh:
                text = fh.read()
        except (OSError, UnicodeDecodeError):
            continue
        ls = langset_mod.langset_for_path(rel, root, fallback, tables)
        for inv in tools_mod.extract_invocations(text, names, rel, ls, tables):
            # Under `scan --diff`, all three channels describe the diff alone.
            if not _is_added(added, rel, inv.line_no):
                continue
            version = versions.get(inv.tool, "")
            if not version:
                # Counted, never a finding and never silence (ADR-0147). The
                # flag bit carries the second count: invocations with a long
                # flag this would have judged.
                uncaptured.append((inv.tool, bool(inv.flags)))
                continue
            key = (inv.tool, version, inv.subcommand)
            if key not in cache:
                cache[key] = tools_mod.capture_flags(
                    root, inv.tool, version, inv.subcommand,
                    root_governs=inv.tool in root_governed)
            known = cache[key]
            if known is None or not known:
                # None: an uncaptured subcommand, never checked against the root
                # help instead (ASMP-0108). Empty: the governing help names no
                # long flag. Either way nobody could judge the line: a gap.
                gaps.append((inv.tool, inv.subcommand))
                continue
            for flag in inv.flags:
                if flag in known:
                    continue
                near = difflib.get_close_matches(flag, sorted(known), n=1, cutoff=0.7)
                out.append((inv, flag, near[0] if near else ""))
    return out, gaps, uncaptured


def _render_tool_findings_text(result, quiet: bool = False, report=None) -> int:
    """Render `_tool_flag_findings`' result as text; return how many findings.

    `result` is its (findings, gaps, uncaptured), or None when no tool is
    declared -- and then nothing is printed at all: a repo with no `.reg/tools`
    must not pay a line of output for a subsystem it does not use.

    `report` picks the form of the findings. `(files, tail)` is `reg tool
    flags`' full report: a headline naming the file count when there is
    nothing to report, otherwise every finding with the line it came from.
    None is `reg scan`'s section: one line per finding and a pointer to the
    full report. Either way BOTH not-checked channels follow, in that order,
    and --quiet suppresses the two identically and leaves the findings alone
    (ADR-0147).
    """
    if result is None:
        return 0
    findings, gaps, uncaptured = result
    if report is not None:
        files_checked, tail = report
        if not findings:
            if not quiet:
                print(f"reg tool flags: no unknown flags in {files_checked} file(s){tail}.")
        else:
            for inv, flag, near in findings:
                hint = f"  did you mean: {near}" if near else ""
                print(f"{inv.path}:{inv.line_no}: {flag!r} not in {inv.tool} help{hint}")
                print(f"    {inv.text}")
            files = len({inv.path for inv, _flag, _near in findings})
            print(f"\nreg tool flags: {len(findings)} unknown flag(s) in {files} file(s){tail}.")
            print("  Advisory only. A flag held in a variable or passed through to an "
                  "inner command reads the same way.")
            print("  Mark the line `@reg <id>` to retire it here.")
    elif findings:
        print(f"\n  {len(findings)} unknown tool flag(s):")
        for inv, flag, near in findings:
            hint = f"  did you mean: {near}" if near else ""
            print(f"    {inv.path}:{inv.line_no}: {flag} not in {inv.tool} help{hint}")
        print("  Advisory only, and the same caveats apply: a flag held in a "
              "variable or passed through reads the same way.")
        print("  Full report, with the line each came from: reg tool flags")
    if quiet:
        return len(findings)

    # Channel 1, gaps: the tool has a capture that does not reach the line. A
    # pair with "" for its subcommand (an empty capture) gets a recapture, never
    # a `--sub` remedy that could not help.
    if gaps:
        pairs = sorted({(tool, sub) for tool, sub in gaps})
        shown = ", ".join((f"{t} {s}" if s else t) for t, s in pairs[:8])
        if len(pairs) > 8:
            shown += ", ..."
        print(f"\n  {len(gaps)} invocation(s) had no capture to check against, so "
              f"were not checked: {shown}")
        # One pair, from the sorted list: the same on every run, never mixed
        # from two gaps (`reg tool add git --sub curl`).
        tool, sub = pairs[0]
        remedy = (f"reg tool add {tool} --sub {sub} && reg tool capture {tool} -f"
                  if sub else f"reg tool capture {tool} -f")
        print(f"  Capture the help that governs them, e.g.: {remedy}")

    # Channel 2, uncaptured: no capture at all, so the remedy is a capture. The
    # per-tool counts, busiest first, say which capture to make first.
    if uncaptured:
        counts: dict[str, int] = {}
        for tool, _has_flags in uncaptured:
            counts[tool] = counts.get(tool, 0) + 1
        flagged = sum(1 for _tool, has_flags in uncaptured if has_flags)
        # Busiest first, ties broken by name so the line is the same on every run.
        ranked = sorted(counts.items(), key=lambda kv: (-kv[1], kv[0]))
        shown = ", ".join(f"{t} ({n})" for t, n in ranked[:8])
        if len(ranked) > 8:
            shown += ", ..."
        # Two numbers, each with its unit, and neither substitutes for the
        # other: every unchecked invocation, and those carrying a long flag.
        print(f"\n  {len(uncaptured)} invocation(s) of {len(ranked)} tool(s) with "
              f"nothing captured, so were not checked, {flagged} of them carrying "
              f"a long flag: {shown}")
        print(f"  Capture their help, e.g.: reg tool capture {ranked[0][0]}")
    return len(findings)


def _render_tool_findings_json(result):
    """`_tool_flag_findings`' result as JSON: every finding, and both
    not-checked channels counted per tool, since a count without its unit is
    how a channel comes to mean something else. None (no tool declared) stays
    None, which `scan --json` prints as `null`."""
    if result is None:
        return None
    findings, gaps, uncaptured = result
    gap_counts: dict[tuple, int] = {}
    for pair in gaps:
        gap_counts[pair] = gap_counts.get(pair, 0) + 1
    unc: dict[str, list] = {}
    for tool, has_flags in uncaptured:
        row = unc.setdefault(tool, [0, 0])
        row[0] += 1
        row[1] += bool(has_flags)
    return {
        "unknown_flags": [{"path": inv.path, "line": inv.line_no, "tool": inv.tool,
                           "flag": flag, "suggestion": near or None}
                          for inv, flag, near in findings],
        "not_checked": [{"tool": t, "subcommand": sub or None, "invocations": n}
                        for (t, sub), n in sorted(gap_counts.items())],
        "uncaptured": [{"tool": t, "invocations": n, "with_flags": f}
                       for t, (n, f) in sorted(unc.items())],
    }


def cmd_tool_flags(args) -> int:
    """Advisory: exits 0 WITH findings unless `--strict` (ASMP-0118).

    A help text does not list every flag, and a flag in a variable or passed
    through reads like an invented one, so a gate here would teach suppression.
    `--strict` is for a caller who has decided otherwise; nothing here uses it.
    """
    tools_mod = _tools()
    root = args.root
    specs, errors = tools_mod.load_tools(root)
    for msg in errors:  # ADR-0473
        print(f"reg: {msg}", file=sys.stderr)

    # `Config.load`, not `Store(root).load()`: three config keys, no records.
    try:
        language_config = store_mod.Config.load(root)
        skip_dirs = language_config.skip_dirs
        scan_exclude = language_config.scan_exclude
    except OSError:
        skip_dirs, language_config, scan_exclude = [], None, []

    # Skipped directories are refused even when named (ADR-0102), in the
    # resolver `scan` and `tool discover` share.
    resolved, skipped = _inspect_targets(root, args.paths, skip_dirs,
                                         "reg tool flags", scan_exclude)
    targets = [rel for rel in resolved if not _is_capture_path(rel)]
    tail = f", {skipped} skipped" if skipped else ""

    result = _tool_flag_findings(root, specs, targets, language_config)
    found = _render_tool_findings_text(result, args.quiet, report=(len(targets), tail))
    return 1 if (args.strict and found) else EXIT_OK


# ---------------------------------------------------------------------------
# tool discover -- advisory: commands nobody declared
# ---------------------------------------------------------------------------

def _print_discover_hidden(hidden: int) -> None:
    """Say how many candidates the default view is hiding, and how to see them
    (ADR-0107).

    Worded to stand alone, with no "more": under `-q` it can be the only line.
    "on this machine" is load-bearing: resolution is `shutil.which`, so the
    default view depends on PATH, and `--all` is the machine-independent one.
    """
    if hidden <= 0:
        return
    print(f"  {hidden} candidate(s) resolve to no binary on this machine and "
          f"are hidden; pass --all to see them.")


def cmd_tool_discover(args) -> int:
    """Advisory. It PROPOSES; it never asserts, and it always exits 0.

    Its input is every word in command position that is neither declared nor
    trivial, which includes `if`, `local` and `e.g.`. No `--strict`, unlike
    `scan` and `tool flags`: it compares words against a vocabulary, and no
    repo is ever clean by that measure.

    By default it proposes only candidates that resolve to a binary; the rest
    are hidden, never dropped, their count is printed, and `--all` shows them
    annotated (ADR-0107).
    """
    tools_mod = _tools()
    root = args.root
    st = store_mod.Store(root).load()
    # The manifest Store.load read with the records: one snapshot.
    specs, errors = st.tools, st.tool_errors
    # A line that could not be parsed would be proposed as undeclared (ADR-0473).
    for msg in errors:
        print(f"reg: {msg}", file=sys.stderr)
    declared = {s.name for s in specs}
    trivial, trivial_errors = tools_mod.load_trivial(st.config.tool_ignore)
    # Reported, and the run goes on: noisier, not wrong (ADR-0464).
    for msg in trivial_errors:
        print(f"reg: {msg}", file=sys.stderr)
    skip_dirs = st.config.skip_dirs

    # Skipped directories go through the shared resolver (ADR-0102), and the
    # capture tree is excluded as in `tool flags`. The skip count is dropped
    # here alone: discover reports names, not a file tally, and the resolver
    # already said on stderr which path was not read.
    resolved, _skipped = _inspect_targets(root, args.paths, skip_dirs,
                                          "reg tool discover",
                                          st.config.scan_exclude)
    targets = [rel for rel in resolved if not _is_capture_path(rel)]

    counts = tools_mod.discover(root, targets, declared, trivial,
                                st.config.langset, st.config.languages)
    counts = {n: c for n, c in counts.items() if c >= args.min_uses}
    # One PATH lookup per name, shared by the filter and the annotation.
    resolved = {n for n in counts if tools_mod.find_binary(n)}
    hidden = 0
    if not args.all:
        hidden = len(counts) - len(resolved)
        counts = {n: c for n, c in counts.items() if n in resolved}

    if not counts:
        if not args.quiet:
            print("reg tool discover: nothing undeclared above the threshold.")
        # Outside the -q guard: an all-hidden run is not nothing to say (ADR-0107).
        _print_discover_hidden(hidden)
        return EXIT_OK

    print(f"reg tool discover: {len(counts)} undeclared command(s), most-used first:")
    for name, count in sorted(counts.items(), key=lambda kv: (-kv[1], kv[0])):
        # Inert under the default, where every name resolves: one rendering.
        resolves = "" if name in resolved else "   (resolves to no binary)"
        print(f"  {count:5d}  {name}{resolves}")
    print("\n  Advisory. Declare one with: reg tool add <name>")
    print("  Silence one for this project with `tool_ignore:` in .reg/config.")
    # Printed in both branches, whatever -q says (ADR-0107).
    _print_discover_hidden(hidden)
    return EXIT_OK


# ---------------------------------------------------------------------------
# lint
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# scan -- Class 2, advisory, never blocking
# ---------------------------------------------------------------------------

_HUNK_RE = re.compile(r"^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@")


def _lines_added_since(root: str, ref: str):
    """{path: set of line numbers added since REF}, or a str saying why git
    could not answer. A file git does not track yet is ALL new, as `None`.

    Lines, not files: the pre-commit hook passes whole files, so touching a file
    with forty old sites reported forty (TODO-0434). `--relative` keeps paths
    relative to the registry root when that is a subdirectory of the git
    repository, and `-U0` makes every hunk exactly the added lines.
    """
    import subprocess

    def git(*argv):
        return subprocess.run(["git", "-C", root, *argv], capture_output=True,
                              text=True, check=False)

    try:
        probe = git("rev-parse", "--verify", "-q", f"{ref}^{{commit}}")
    except OSError as exc:
        return f"git could not be run ({exc.strerror})"
    if probe.returncode != 0:
        return f"{ref!r} is not a commit git can resolve here"
    # Names as they are on disk: no C-quoting of non-ASCII names, and the
    # a/ b/ prefixes fixed whatever diff.mnemonicPrefix or diff.noprefix say.
    # A name git still quotes (a quote, a backslash, a control character) is
    # unquoted by _git_path; a name holding a space gets a trailing tab.
    diff = git("-c", "core.quotePath=false", "diff", "-U0", "--no-color", "--no-ext-diff",
               "--relative", "--src-prefix=a/", "--dst-prefix=b/", ref, "--", ".")
    if diff.returncode != 0:
        return f"git diff {ref} failed: {diff.stderr.strip()}"
    added: dict[str, set | None] = {}
    current = None
    in_header = False
    for line in diff.stdout.split("\n"):
        # A file's header runs from its `diff --git` line to its first hunk.
        # Inside a hunk, an added line reading `++ x` shows as `+++ x`, which is
        # content, not the next file.
        if line.startswith("diff --git "):
            in_header, current = True, None
            continue
        if in_header and line.startswith("+++ "):
            target = _git_path(line[4:].rstrip("\t"))
            current = None if target == "/dev/null" else target[2:] if target.startswith("b/") else target
            if current is not None:
                added.setdefault(current, set())
            continue
        m = _HUNK_RE.match(line)
        if m:
            in_header = False
            if current is not None:
                start, count = int(m.group(1)), int(m.group(2) or "1")
                added[current].update(range(start, start + count))
    untracked = git("ls-files", "-z", "--others", "--exclude-standard", "--", ".")
    for rel in untracked.stdout.split("\0"):
        if rel:
            added[rel] = None
    return added


def _git_path(name: str) -> str:
    """A path as git prints it in a diff header, unquoted.

    Git C-quotes a name holding a quote, a backslash or a control character
    (and, without core.quotePath=false, any non-ASCII byte): `"b/caf\\303\\251"`.
    Left quoted, the name matched no file and the file dropped out of the scan.
    """
    if len(name) < 2 or name[0] != '"' or name[-1] != '"':
        return name
    escapes = {"a": 7, "b": 8, "f": 12, "n": 10, "r": 13, "t": 9, "v": 11, '"': 34, "\\": 92}
    out = bytearray()
    body, i = name[1:-1], 0
    while i < len(body):
        ch = body[i]
        if ch == "\\" and i + 1 < len(body):
            nxt = body[i + 1]
            if re.fullmatch(r"[0-7]{3}", body[i + 1:i + 4]):
                out.append(int(body[i + 1:i + 4], 8))
                i += 4
                continue
            if nxt in escapes:
                out.append(escapes[nxt])
                i += 2
                continue
        out.extend(ch.encode("utf-8"))
        i += 1
    return out.decode("utf-8", "surrogateescape")


def _is_added(added, rel: str, line_no: int) -> bool:
    """Whether a line is new since the --diff ref. `added` None: no --diff."""
    if added is None:
        return True
    if rel not in added:
        return False
    lines = added[rel]
    return lines is None or line_no in lines


def _scan_tool_pass(root: str, rels, language_config=None, specs=None, errors=None,
                    added=None):
    """`reg scan`'s tool pass, computed: (findings, gaps, uncaptured), or None.

    None means no tool is declared: the pass did not run, which `--json`
    reports as `null`, since "nothing declared" and "declared and clean" are
    different answers. The manifest's parse errors go to stderr here, once,
    whichever renderer follows (ADR-0473). It is part of `reg scan` so that
    one command covers everything advisory.

    `specs`/`errors` are the manifest the caller already loaded (`st.tools`).
    Without them (a tree with no readable store) the manifest is read here, so
    losing the store never drops the tool pass.
    """
    if specs is None:
        # Gated on the subsystem being live, so a repo with no manifest never
        # imports it (ADR-0270).
        try:
            live = _tools_live(root)
        except OSError as exc:
            # The config itself is unreadable: whether tools are `off` cannot
            # be known, so the pass is skipped, and says so.
            live, errors = False, [f"tool pass skipped: .reg/config cannot be read ({exc.strerror})"]
        if live:
            specs, errors = _tools().load_tools(root)
        else:
            specs, errors = [], errors or []
    for msg in errors or ():
        print(f"reg: {msg}", file=sys.stderr)
    if not specs:
        return None
    targets = [rel for rel in rels if not _is_capture_path(rel)]
    return _tool_flag_findings(root, specs, targets, language_config, added)


def cmd_scan(args) -> int:
    """Count fallback-shaped sites in the given files. Exits 0 by design.

    `lint` blocks because every rule it runs is zero-false-positive. This does
    not block because none of its rules can be: whether a `2>/dev/null` hides a
    real failure or correctly silences a probe is intent, and intent is not in
    the text. A gate that is wrong even occasionally teaches a suppression, and
    suppression becomes reflex -- after which the check reports zero forever.

    So it reports a number and lets the trend be the pressure. `--strict` exists
    for a caller that has decided otherwise for its own repo; nothing here uses
    it, and it is deliberately not the default.
    """
    root = args.root

    st = None
    try:
        st = store_mod.Store(root).load()
    except OSError as exc:
        print(f"reg scan: the registry cannot be read ({exc.strerror}); scanning "
              "without its config", file=sys.stderr)
        st = None
    skip_dirs = st.config.skip_dirs if st is not None else []
    scan_exclude = st.config.scan_exclude if st is not None else []
    # `.reg/config`'s langset:, and the ONE thing it decides -- see
    # langset_for_path. None when there is no store to ask, which is the same
    # state as before it meant anything.
    language_config = st.config if st is not None else None
    tables = language_config.languages if language_config else langset_mod.DEFAULTS
    fallback = language_config.langset if language_config else None
    # Loaded WITH the records, so the tool pass below reads the same manifest
    # snapshot this run already has. None means there was no store to ask, and
    # `_scan_tool_pass` reads `.reg/tools` itself in that case.
    scan_specs = st.tools if st is not None else None
    scan_tool_errors = st.tool_errors if st is not None else None

    # A config note is a fact about `.reg/config` -- an entry `Config` could not
    # read and ignored rather than raising over, because the hook loads this
    # file on every prompt. Printed ONCE, here, rather than per scanned file:
    # the reader has to be told the entry did nothing, and a diagnostic repeated
    # per file is the one people learn to scroll past. stderr and no change to
    # the exit code, like the langset messages below.
    if st is not None:
        for note in st.config.notes:
            print(f"reg scan: {note}", file=sys.stderr)

    cache: dict[str, list] = {}
    sites, scanned, uncovered_files = [], 0, set()
    # Resolved ONCE, and kept: the normalisation used to happen inside the loop
    # below and be thrown away, so anything downstream that reached for `paths`
    # got whatever the caller typed -- and `os.path.join(root, <absolute>)`
    # returns the absolute path, reading outside the repo or nothing at all.
    scan_targets, skipped = _inspect_targets(root, args.paths, skip_dirs,
                                             "reg scan", scan_exclude)
    skip_tail = f", {skipped} skipped" if skipped else ""
    # --diff: only what this change added. The sites on older lines are still
    # FOUND and counted -- `withheld` -- and every rendering says how many, so a
    # quiet diff run means "nothing new", never "nothing there" (ADR-0147).
    added = None
    withheld = 0
    if args.diff:
        added = _lines_added_since(root, args.diff)
        if isinstance(added, str):
            return _die(f"--diff: {added}", EXIT_USAGE)
        scan_targets = [rel for rel in scan_targets if rel in added]
    for rel in scan_targets:
        full = os.path.join(root, rel)
        name = langset_mod.langset_for_path(rel, root, fallback, tables)
        if not name:
            continue
        if name not in cache:
            # Loaded once per langset, so the messages print once: a broken
            # rule line would otherwise be reported for every file of that
            # language, which is how a real diagnostic becomes the thing people
            # scroll past. stderr, and the exit code does not move -- a
            # unparseable ruleset is a fact about this checkout, not a finding
            # about the code, and `reg scan` must never block.
            # root, so `<root>/.reg/langsets/<name>.conf` overlays the shipped
            # rules. Loaded once per langset, so the messages print once.
            cache[name], errs = langset_mod.load_langset(name, root=root)
            for err in errs:
                print(f"reg scan: {err}", file=sys.stderr)
        rules = cache[name]
        if not rules:
            continue
        scanned += 1
        try:
            with open(full, "r", encoding="utf-8") as fh:
                text = fh.read()
        except (OSError, UnicodeDecodeError):
            continue
        found = langset_mod.scan_text(text, rules, rel, langset=name, tables=tables)
        if added is not None:
            kept = [site for site in found if _is_added(added, rel, site.line_no)]
            withheld += len(found) - len(kept)
            found = kept
        if found:
            sites.extend(found)
            if st is not None and not st.for_path(rel):
                uncovered_files.add(rel)

    if args.json:
        import json
        tool_pass = _render_tool_findings_json(
            _scan_tool_pass(root, scan_targets, language_config,
                            scan_specs, scan_tool_errors, added))
        by_rule: dict[str, int] = {}
        for site in sites:
            by_rule[site.rule_id] = by_rule.get(site.rule_id, 0) + 1
        print(json.dumps({
            "scanned": scanned,
            "skipped": skipped,
            "sites": [{"path": s.path, "line": s.line_no, "rule": s.rule_id,
                       "gloss": s.gloss, "text": s.text} for s in sites],
            "by_rule": by_rule,
            # null without a store: "no record governs it" cannot be asked.
            "ungoverned_files": sorted(uncovered_files) if st is not None else None,
            "tools": tool_pass,
            # null without --diff; otherwise the ref and the sites it held back.
            "diff": ({"ref": args.diff, "withheld": withheld}
                     if args.diff else None),
        }, indent=2))
        hits = len(sites) + (len(tool_pass["unknown_flags"]) if tool_pass else 0)
        return 1 if (args.strict and hits) else EXIT_OK

    # Called before BOTH returns, and last in each: a file with clean fallbacks
    # and a mistyped flag is the commonest case there is, and it leaves through
    # the early return below -- a tool section written only above the final
    # `return` would never be reached by it.
    new_word = "new " if args.diff else ""
    since = f" since {args.diff}" if args.diff else ""
    held = (f"; {withheld} on lines {args.diff} already had, not shown"
            if args.diff and withheld else "")
    if not sites:
        if not args.quiet:
            print(f"reg scan: no {new_word}fallback-shaped sites{since} in "
                  f"{scanned} scanned file(s){skip_tail}{held}.")
        tool_hits = _render_tool_findings_text(
            _scan_tool_pass(root, scan_targets, language_config,
                            scan_specs, scan_tool_errors, added), args.quiet)
        # --strict gates EVERY pass. A caller who wires `reg scan --strict`
        # and gets a gate over one of the things it reports has a fraction of
        # a gate and no way to know which fraction.
        return 1 if (args.strict and tool_hits) else EXIT_OK

    if args.verbose:
        for site in sites:
            print(f"{site.path}:{site.line_no}: {site.rule_id} -- {site.gloss}")
            print(f"    {site.text}")
        print("")

    files = len({s.path for s in sites})
    print(f"reg scan: {len(sites)} {new_word}fallback-shaped site(s){since} in {files} of "
          f"{scanned} scanned file(s){skip_tail}{held}.")

    # Per rule, RAREST FIRST. One total is unreadable and therefore ignorable:
    # on this repo three rules produce 95% of all hits, because `${VAR:-}`,
    # `2>/dev/null` and `|| true` describe the language rather than a finding --
    # and they bury the tail, which is where anything worth reading lives.
    # Ordering by rarity puts a single `nan-to-num` above 696 idiomatic defaults
    # without deciding for the reader which rules matter.
    counts: dict[str, int] = {}
    gloss: dict[str, str] = {}
    for site in sites:
        counts[site.rule_id] = counts.get(site.rule_id, 0) + 1
        gloss.setdefault(site.rule_id, site.gloss)
    for rule_id, n in sorted(counts.items(), key=lambda kv: (kv[1], kv[0])):
        print(f"  {n:5d}  {rule_id:<22} {gloss[rule_id]}")

    if uncovered_files:
        print(f"\n  {len(uncovered_files)} of those file(s) have no governing record.")
    print("  Advisory only. A correct fallback is common; an unrecorded one is the risk.")
    print("  Record one with `reg new`, or mark the line `@reg <id>` to retire it here.")
    _render_tool_findings_text(
        _scan_tool_pass(root, scan_targets, language_config,
                        scan_specs, scan_tool_errors, added), args.quiet)
    return 1 if args.strict else EXIT_OK


#: What `reg mcp` prints when the SDK is missing: the one install that adds it.
_MCP_INSTALL = "uv tool install --force 'chestertons-fence[mcp]=={v}'"


def cmd_mcp(args) -> int:
    """Serve the registry at the resolved root as read-only MCP tools over
    stdio (ADR-0527). The SDK is an optional extra, imported here and nowhere
    else, so reg without it loses this one command."""
    try:
        from reglib import mcp_server
    except ImportError as exc:  # @reg 0527
        return _die(f"mcp: the MCP SDK is not installed ({exc}). It ships as an "
                    f"extra: {_MCP_INSTALL.format(v=__version__)}")
    return mcp_server.serve(sys.modules[__name__], args.root)


def _draft_missing(st, paths, added, who: str):
    """(drafts, scanned files) for every unrecorded fallback-shaped site in
    ``paths`` (default the whole tree), restricted to ``added`` lines when it
    is a `_lines_added_since` map. Shared by `reg suggest` and `reg report`,
    so the two can never draft differently. Notes go to stderr under ``who``."""
    from reglib import suggest as suggest_mod

    root = st.root
    targets, _skipped = _inspect_targets(root, paths, st.config.skip_dirs,
                                         who, st.config.scan_exclude)
    if added is not None:
        targets = [rel for rel in targets if rel in added]
    cache: dict = {}
    drafts, scanned = [], 0
    for rel in targets:
        name = suggest_mod.scannable(root, rel, st.config)
        if not name:
            continue
        if name not in cache:
            cache[name], errs = langset_mod.load_langset(name, root=root)
            for err in errs:
                print(f"{who}: {err}", file=sys.stderr)
        if not cache[name]:
            continue
        try:
            with open(os.path.join(root, rel), "r", encoding="utf-8") as fh:
                text = fh.read()
        except (OSError, UnicodeDecodeError) as exc:
            # Said, not skipped: a file left out must not read as clean (ADR-0147).
            print(f"{who}: {rel} cannot be read ({exc}); not drafted", file=sys.stderr)
            continue
        scanned += 1
        only = None
        if added is not None:
            only = {n for n in range(1, text.count("\n") + 2) if _is_added(added, rel, n)}
        drafts.extend(suggest_mod.drafts_for(root, rel, text, cache[name], name,
                                             st.for_path(rel), only, st.config.languages))
    return drafts, scanned


def cmd_report(args) -> int:
    """Markdown for a pull request: the records governing what changed since
    REF, narrowed to the changed lines, and the unrecorded fallbacks it adds
    (ADR-0529). Writes nothing and exits 0 unless REF cannot be read: like
    scan and suggest it informs a reviewer, and `reg lint` is the gate."""
    import subprocess
    from reglib import report as report_mod

    root = args.root
    st = store_mod.Store(root).load()
    for note in st.config.notes:
        print(f"reg report: {note}", file=sys.stderr)
    added = _lines_added_since(root, args.diff)
    if isinstance(added, str):
        return _die(f"--diff: {added}", EXIT_USAGE)
    gone = subprocess.run(
        ["git", "-C", root, "-c", "core.quotePath=false", "diff", "--name-only", "-z",
         "--diff-filter=D", "--relative", args.diff, "--", "."],
        capture_output=True, text=True, check=False)
    deleted = {p for p in gone.stdout.split("\0") if p} if gone.returncode == 0 else set()
    if gone.returncode != 0:
        # Said, not skipped: a deleted file's records are the ones most likely
        # to need retiring, and a report missing them must say so (ADR-0147).
        print(f"reg report: deleted files could not be listed: {gone.stderr.strip()}",
              file=sys.stderr)
    hide = set(st.config.hook_hide_dispositions)
    entries = []
    for rel in sorted(set(added) | deleted):
        # Skipped directories are outside every inspection path (ADR-0102).
        if anchors.path_is_skipped(rel, st.config.skip_dirs, include_leaf=True):
            continue
        lines = added.get(rel)
        records = st.for_path(rel)
        settled = [r for r in records if r.disposition in hide]
        records = [r for r in records if r.disposition not in hide]
        elsewhere = []
        if lines and records and rel not in deleted:
            spans, start, prev = [], None, None
            for n in sorted(lines):
                if start is not None and n == prev + 1:
                    prev = n
                    continue
                if start is not None:
                    spans.append((start, prev))
                start = prev = n
            spans.append((start, prev))
            try:
                records, elsewhere = st.narrow_to_lines(records, rel, spans)
            except Exception:  # noqa: BLE001 -- narrowing is an optimisation
                # The whole file is the answer, as in the hook (ADR-0114).
                elsewhere = []
        here = anchors.norm_rel(rel)
        scoped = {r.id for r in records
                  if any(anchors.norm_rel(s.partition("::")[0].strip()) == here
                         for s in r.symbols)}
        entries.append(report_mod.FileEntry(rel, lines=lines, deleted=rel in deleted,
                                            records=records, elsewhere=elsewhere,
                                            settled=settled, scoped=scoped))
    drafts, _scanned = _draft_missing(st, None, added, "reg report")
    overrides = _overrides_since(root, st, args.diff)
    link = None
    if args.link_base:
        base_url = args.link_base.rstrip("/") + "/"
        link = lambda path: base_url + path  # noqa: E731
    print(report_mod.render(entries, drafts, base=args.diff, version=__version__,
                            link=link, budget=args.budget, overrides=overrides), end="")
    return EXIT_OK


def _overrides_since(root: str, st, ref: str) -> list:
    """The records that were settled at REF and that the change removes,
    re-dispositions or rewrites the reason or falsifier of (ADR-0556).

    An agent told to change governed code may supersede the record rather than
    follow it, and the report then showed only the new record's reason. This
    reads each changed record file as it was at REF, so the reason it gave is
    still in front of the reviewer. A record still open at REF is not settled:
    deciding it is progress, not an override."""
    import subprocess
    from reglib import report as report_mod

    dirs = sorted({*st.config.record_dirs, st.config.adr_dir})
    diff = subprocess.run(
        ["git", "-C", root, "-c", "core.quotePath=false", "diff", "--name-only", "-z",
         "--no-renames", "--diff-filter=MD", "--relative", ref, "--", *dirs],
        capture_output=True, text=True, check=False)
    if diff.returncode != 0:
        # Said, not skipped: an override the report cannot see is the one a
        # reviewer most needs to hear about (ADR-0147).
        print(f"reg report: changed records could not be listed: {diff.stderr.strip()}",
              file=sys.stderr)
        return []
    by_id = {r.id: r for r in st.records}
    out = []
    for rel in sorted(p for p in diff.stdout.split("\0") if p.endswith(".md")):
        show = subprocess.run(["git", "-C", root, "show", f"{ref}:./{rel}"],
                              capture_output=True, text=True, check=False)
        try:
            if show.returncode != 0:
                raise frontmatter.FrontmatterError(show.stderr.strip(), 0)
            old = frontmatter.parse(frontmatter.split(show.stdout)[0])
        except frontmatter.FrontmatterError as exc:
            print(f"reg report: {rel} at {ref} could not be read, so a change to it is "
                  f"not reported: {exc}", file=sys.stderr)
            continue
        rid = str(old.get("id", ""))
        if not rid or record_mod.Record(meta=old, body="").is_open:
            continue
        new = by_id.get(rid)
        if new is not None and all(
                str(new.meta.get(k, "") or "").strip() == str(old.get(k, "") or "").strip()
                for k in ("disposition", "superseded_by", "reason", "reopen_when")):
            continue
        by = [r for r in st.records if rid in r.supersedes]
        out.append(report_mod.Override(rid, old, new, by))
    return out


def cmd_suggest(args) -> int:
    """Draft the `reg new` command each unrecorded fallback-shaped site is
    missing, one per enclosing function (ADR-0525). Writes nothing and exits
    0, like scan: the reason is the author's to give, so a draft is a
    question, never a finding."""
    import json

    root = args.root
    st = store_mod.Store(root).load()
    for note in st.config.notes:
        print(f"reg suggest: {note}", file=sys.stderr)
    added = None
    if args.diff:
        added = _lines_added_since(root, args.diff)
        if isinstance(added, str):
            return _die(f"--diff: {added}", EXIT_USAGE)
    drafts, scanned = _draft_missing(st, args.paths, added, "reg suggest")

    sites = sum(len(d.sites) for d in drafts)
    if args.json:
        print(json.dumps({"scanned": scanned,
                          "diff": args.diff or None,
                          "drafts": [d.as_json() for d in drafts]}, indent=2))
        return EXIT_OK
    since = f" added since {args.diff}" if args.diff else ""
    if not drafts:
        print(f"reg suggest: no unrecorded fallback-shaped sites{since} in "
              f"{scanned} scanned file(s).")
        return EXIT_OK
    for d in drafts:
        where = f"in {d.symbol}" if d.symbol else "at module level"
        print(f"{d.path}:{','.join(str(n) for n in d.lines)}  {where}")
        for s in d.sites:
            print(f"    line {s.line_no}: {s.rule_id} -- {s.gloss}")
        if d.covering:
            print(f"  {', '.join(d.covering)} already names {d.symbol}; if it covers "
                  f"this, mark the line(s) `{d.comment} @reg <its number>`. Otherwise:")
        print(f"  {d.command()}")
        print(f"  then add `{d.marker()}` to "
              f"{'that line' if len(d.sites) == 1 else 'each of those lines'}")
        print("")
    files = len({d.path for d in drafts})
    print(f"reg suggest: {sites} unrecorded fallback-shaped site(s){since} in "
          f"{len(drafts)} function(s) or module(s) across {files} file(s). Fill in "
          f"the <placeholders> and run the ones that are deliberate; make the "
          f"rest fail loudly.")
    return EXIT_OK


# ---------------------------------------------------------------------------
# verify
# ---------------------------------------------------------------------------

def cmd_verify(args) -> int:
    """Run the selected records' checks. Every decision is in `reglib/verify.py`.

    This body is deliberately a two-liner: the module it calls is the one thing
    in this CLI that executes repository-supplied commands, and the import
    that keeps it unreachable from lint and the hooks is only a boundary while
    `cmd_verify` is the ONLY place that crosses it.
    """
    # `--migrate` is a MODE, not a filter: it rewrites fields and runs nothing,
    # so a selector beside it has two readings -- "list what would be split" and
    # "run these records' checks" -- and in an opted-in repository the wrong one
    # EXECUTES commands the caller never asked to run. Refused on the same
    # grounds `select` refuses ids beside --all: a caller who passed both had
    # one of them in mind.
    if args.migrate and (args.ids or args.all or args.changed):
        print("reg verify: --migrate takes no record selector; it looks at every "
              "record", file=sys.stderr)
        return EXIT_USAGE
    # --apply alone is a writing flag with no plan behind it.
    if args.apply and not args.migrate:
        print("reg verify: --apply is only meaningful with --migrate", file=sys.stderr)
        return EXIT_USAGE

    st = _open_store(args)
    if args.migrate:
        # No config notes and no `verify: enabled` question: the migration reads
        # and writes records and never executes a check, so the key that gates
        # execution has nothing to say about it.
        return _verify().migrate(st, apply_=args.apply)
    # The config notes, here as `reg new` and `reg scan` print them: stderr, no
    # change to the exit code. `verify` is the one key whose misspelling is
    # invisible in this command's OUTPUT -- `verify: enabld` prints the commands
    # and the notice, which is exactly what a repository that never opted in
    # prints -- so the reader has to be told the key did nothing.
    for note in st.config.notes:
        print(f"reg verify: {note}", file=sys.stderr)
    timeout = args.timeout if args.timeout is not None else float(st.config.verify_timeout)
    jobs = args.jobs if args.jobs is not None else st.config.verify_jobs
    if not 0 < timeout < float("inf"):
        return _die("--timeout must be positive and finite", EXIT_USAGE)
    if jobs < 1:
        return _die("--jobs must be a positive whole number", EXIT_USAGE)
    return _verify().run(st, args.ids, all_=args.all, changed=args.changed,
                         print_only=args.print_only, timeout=timeout,
                         as_json=args.json, jobs=jobs, history=not args.no_history,
                         reuse_identical=args.reuse_identical)


def _print_budget_line(st, findings) -> None:
    """One line, printed in --summary-warnings too -- that is the mode the
    pre-commit gate runs -- and on a run whose only warnings are acknowledged:
    the grandfathered pile is exactly what gets collapsed there. Without this
    the ratchet's own state is invisible in the only output anybody reads: how
    much is old, how much this commit added."""
    overs = [f for f in findings if f.rule in ("field-too-long", "field-too-long-new")]
    if overs:
        detail = budget_mod.over_budget(st)
        new = sum(1 for f in overs if f.rule == "field-too-long-new")
        worst = max(detail, key=lambda o: o.overage)
        print(f"{len(overs)} field(s) over budget: {len(overs) - new} grandfathered, {new} new; "
              f"worst {worst.rec.id} {worst.field} {worst.length}/{worst.budget}")


def _lint_hints(st, errors) -> list[str]:
    """The one-command repairs lint can name for these errors -- shared by the
    report and --json, so the two cannot come to suggest different things."""
    hints = []
    # The one finding with a one-command repair, so name it rather than leaving
    # the reader to find `renumber` and work out that it moves ONE record.
    if any(f.rule == "duplicate-id" for f in errors):
        hints.append("reg renumber --collisions")
    # Same idea for a rename: git already knows it happened, so the N dangling
    # globs it leaves are one command, not N hand edits (TODO-0326). Asked only
    # when such an error exists -- git is not started on a clean run -- and
    # named only when the rewrite would actually repair something, so the line
    # never sends anyone to a command that answers "nothing to rewrite".
    if any(f.rule in ("dangling-glob", "bad-symbol") for f in errors):
        ra = _reanchor()
        pairs = ra.git_renames(st.root)
        if pairs:
            fixable = len(ra.plan(st, pairs, "git").changes)
            if fixable:
                hints.append(f"reg reanchor   ({fixable} rewrite(s) follow a rename git sees)")
    # A function renamed in place is the bad-symbol reanchor cannot see: the
    # file did not move. One reg set call carries it (ADR-0522).
    if any(f.rule == "bad-symbol" for f in errors):
        hints.append("reg set ID --drop-symbol OLD --add-symbol NEW   "
                     "(a symbol renamed or moved within its file)")
    return hints


def _print_lint_json(st, findings, errors, warns, args) -> int:
    """`reg lint --json`: every finding, whatever -q or --summary-warnings say,
    acknowledged ones included and marked, and the exit code the report would
    have given -- a CI job reading this
    must not be able to pass a run the gate fails."""
    import json
    overs = [f for f in findings if f.rule in ("field-too-long", "field-too-long-new")]
    new = sum(1 for f in overs if f.rule == "field-too-long-new")
    print(json.dumps({
        "records": len(st.records),
        "errors": len(errors),
        "warnings": len(warns),
        "acknowledged": sum(1 for f in findings if f.ack),
        "findings": [{"rule": f.rule, "severity": f.severity, "path": f.path,
                      "line": f.line, "message": f.message, "acknowledged": f.ack}
                     for f in findings],
        "budget": {"over": len(overs), "grandfathered": len(overs) - new, "new": new},
        # Kept, empty, so the documented --json keys do not change: no lint rule
        # has written a note since the tool rules went.
        "notes": [],
        "hints": _lint_hints(st, errors),
    }, indent=2))
    if errors:
        return EXIT_FINDINGS
    return EXIT_FINDINGS if args.warnings_as_errors else EXIT_OK


def cmd_lint(args) -> int:
    # The two modes that are not a lint run have nothing for --json to carry:
    # a self-test proves the rules and a baseline rewrite is a write. Refused
    # rather than ignored, so a CI job never parses prose it asked not to get.
    if args.json and (args.self_test or args.write_baseline):
        return _die("--json reports a lint run or --budget; not --self-test "
                    "or --write-baseline", EXIT_USAGE)
    if args.self_test:
        checked, failures = lint_mod.self_test(verbose=not args.quiet)
        if failures:
            print(f"\nself-test: {len(failures)} FAILURE(S) of {checked} checks", file=sys.stderr)
            for f in failures:
                print(f"  {f}", file=sys.stderr)
            return EXIT_FINDINGS
        print(f"\nself-test: {checked} checks, every rule's failing path fires")
        return EXIT_OK

    st = _open_store(args)

    # An inventory, not a gate: it exits 0 whatever it finds, because this is
    # the view you open to decide WHICH field to shorten next. Worst first, so
    # the top of the list is where the retrieval surface is actually being spent.
    if args.budget:
        overs = sorted(budget_mod.over_budget(st), key=lambda o: (-o.overage, o.rec.id, o.field))
        if args.json:
            import json
            base = budget_mod.load_baseline(st.root)
            print(json.dumps({
                "budget": st.config.field_budget,
                "over": [{"id": o.rec.id, "field": o.field, "length": o.length,
                          "overage": o.overage, "grandfathered": o.key in base,
                          "path": o.rec.path} for o in overs],
            }, indent=2))
            return EXIT_OK
        for o in overs:
            print(f"+{o.overage} {o.rec.id} {o.field} {o.length}/{o.budget} {o.rec.path}")
        print(f"{len(overs)} field(s) over the {st.config.field_budget}-char budget")
        return EXIT_OK

    # A ratchet only ratchets in one direction, so the default REWRITE is a
    # prune: fields that came back within budget leave the file, and nothing
    # joins it. Growing the baseline is the one move that makes the rule weaker,
    # so it costs a second flag and prints every entry it accepted -- an
    # addition nobody saw is how the 115 got there in the first place. The
    # refusal goes to stderr and still writes the pruned file, because the two
    # halves are independent and a refusal to add is not a reason to keep a
    # stale entry.
    if args.write_baseline:
        # A disabled budget makes `over_budget` empty, so the prune below would
        # be a prune of EVERYTHING: the grandfathering deleted, and every entry
        # a blocking error the moment somebody sets the budget back. Refuse
        # rather than write, because the caller who typed this almost certainly
        # did not mean "empty the file" and would have no copy to restore from.
        if not st.config.field_budget and not st.config.body_budget:
            return _die("field_budget and body_budget are 0 in .reg/config, so there is "
                        "nothing to baseline against -- writing now would delete every entry; "
                        "set a budget first", EXIT_USAGE)
        current = {o.key for o in budget_mod.over_budget(st)}
        current |= {o.key for o in budget_mod.body_over_budget(st)}
        # A budget that is off keeps its entries: pruning them would delete the
        # grandfathering the moment it is switched back on.
        old_all = budget_mod.load_baseline(st.root)
        if not st.config.field_budget:
            current |= {k for k in old_all if k[1] != "body"}
        if not st.config.body_budget:
            current |= {k for k in old_all if k[1] == "body"}
        old = budget_mod.load_baseline(st.root)
        kept = old & current
        new = current - old
        if new and not args.accept_new:
            print(f"reg lint: would have added {len(new)} entr{'y' if len(new) == 1 else 'ies'}, "
                  f"refusing without --accept-new: "
                  + ", ".join(f"{i} {f}" for i, f in sorted(new)), file=sys.stderr)
        if args.accept_new:
            for i, f in sorted(new):
                print(f"accepted {i} {f}")
            kept |= new
        pruned = old - current
        for i, f in sorted(pruned):
            print(f"pruned {i} {f}")
        budget_mod.write_baseline(st.root, kept)
        print(f"{budget_mod.BASELINE_PATH}: {len(kept)} entr{'y' if len(kept) == 1 else 'ies'}")
        return EXIT_OK

    findings = lint_mod.lint(st, check_markers=not args.no_markers)
    errors = [f for f in findings if f.severity == lint_mod.ERROR]
    # Acknowledged warnings are counted, never dropped: one line says how many
    # and where they were accepted, and --acknowledged lists them with their
    # reasons. They stop printing one by one because output that never changes
    # is output nobody reads -- and the error that arrives in it goes unread
    # with it (TODO-0434).
    warns = [f for f in findings if f.severity == lint_mod.WARN and not f.ack]
    acked = [f for f in findings if f.ack]

    if args.json:
        return _print_lint_json(st, findings, errors, warns, args)

    # `lint` already sorted errors first, so a summarised run prints every
    # error verbatim and then one line per warning rule -- the errors are at
    # the top either way, but they are no longer one line in a hundred and
    # thirty. --quiet still wins: it drops warnings entirely.
    summarise = args.summary_warnings and not args.quiet
    for f in findings:
        if f.severity == lint_mod.WARN and (args.quiet or summarise or f.ack):
            continue
        print(f.format())
    if args.acknowledged and not args.quiet:
        for f in acked:
            print(f"{f.format()}\n      acknowledged: {f.ack}")
    if summarise and warns:
        for line in lint_mod.summarise_warnings(warns):
            print(line)
        print("(warnings summarised; run `reg lint` without --summary-warnings "
              "for each one)")

    total = len(st.records)
    ack_tail = ""
    if acked:
        grand = sum(1 for f in acked if f.ack == lint_mod.BASELINE_ACK)
        where = []
        if grand:
            where.append(f"{grand} grandfathered in {budget_mod.BASELINE_PATH}")
        if len(acked) - grand:
            where.append(f"{len(acked) - grand} in {lint_mod.ACKS_PATH}")
        ack_tail = (f", {len(acked)} acknowledged ({'; '.join(where)}"
                    f"{'' if args.acknowledged else '; --acknowledged lists them'})")
    if not errors and not warns:
        print(f"{total} record(s), no findings{ack_tail}")
        _print_budget_line(st, findings)
        return EXIT_OK
    print(f"\n{total} record(s): {len(errors)} error(s), {len(warns)} warning(s){ack_tail}")
    # Printed under --summary-warnings too: that is the mode the pre-commit
    # gate runs, and both hints follow ERRORS, which are never summarised away.
    for hint in _lint_hints(st, errors):
        print(f"run: {hint}")
    _print_budget_line(st, findings)
    if errors:
        return EXIT_FINDINGS
    return EXIT_FINDINGS if args.warnings_as_errors else EXIT_OK


#: Fixed width, so the check names line up and a reader can scan the column.
_DOCTOR_MARK = {doctor_mod.OK: "ok  ", doctor_mod.INFO: "info",
                doctor_mod.WARN: "warn", doctor_mod.FAIL: "FAIL"}


def cmd_doctor(args) -> int:
    """Report how this registry is configured and where it has drifted.

    Reports, never repairs. Exit 0 when nothing is worse than `info`, 1 on a `warn` or a
    `fail`, so it is usable from cron without parsing output.

    `info` deliberately does NOT move the exit code. Several of these checks
    report a deliberate configuration -- `render_targets` unset, a declared tool
    this machine does not have -- and a command that returned 1 forever because
    of one is a command nobody runs twice.
    """
    # Local, like every other `import json` in this file: the hook runs on every
    # prompt and pays module-import cost, so the json machinery is loaded by the
    # commands that need it and by nothing else.
    import json

    st = _open_store(args)
    cap = st.config.hook_field_cap

    def _render_diff(targets):
        wanted = render_mod.plan(
            st, targets, lambda r: _render_record(r, compact=True, field_cap=cap))
        return render_mod.diff(args.root, wanted, targets, st.config)

    # create=False: reporting on the state directory must not CREATE it.
    state_path = _hook_state_path()
    state_dir = _hook_state_dir(create=False)
    errors_log = os.path.join(state_dir, _HOOK_ERRORS_LOG) if state_dir else None
    findings = doctor_mod.run(st, state_dir=state_dir, state_path=state_path,
                              errors_log=errors_log, render_diff=_render_diff)

    if args.json:
        print(json.dumps({
            "root": args.root,
            "severity": doctor_mod.worst(findings),
            "checks": [{"check": f.check, "severity": f.severity,
                        "summary": f.summary, "detail": list(f.detail),
                        "remedy": f.remedy} for f in findings],
        }, indent=2, sort_keys=True))
    else:
        for f in findings:
            if args.quiet and f.severity == doctor_mod.OK:
                continue
            print(f"[{_DOCTOR_MARK[f.severity]}] {f.check}: {f.summary}")
            for line in f.detail:
                print(f"         {line}")
            if f.remedy:
                print(f"         -> {f.remedy}")
        counts: dict[str, int] = {}
        for f in findings:
            counts[f.severity] = counts.get(f.severity, 0) + 1
        tally = ", ".join(f"{counts[s]} {s}"
                          for s in (doctor_mod.FAIL, doctor_mod.WARN,
                                    doctor_mod.INFO, doctor_mod.OK)
                          if counts.get(s))
        # Printed even under --quiet: a report whose only output is silence is
        # indistinguishable from a command that did not run.
        print(f"doctor: {len(findings)} check(s) -- {tally}")

    top = doctor_mod.worst(findings)
    return (EXIT_FINDINGS
            if doctor_mod.SEVERITY_ORDER[top] >= doctor_mod.SEVERITY_ORDER[doctor_mod.WARN]
            else EXIT_OK)


# ---------------------------------------------------------------------------
# hook -- the retrieval half, called by a Claude Code hook
# ---------------------------------------------------------------------------

_APPLY_PATCH_FILE = re.compile(r"^\*\*\* (?:(?:Update|Add|Delete) File|Move to): (.+)$", re.M)


def _hook_edit_spans(payload: dict, root: str, rel: str) -> "list[tuple[int, int]] | None":
    """The 1-based inclusive line ranges a Claude Edit or MultiEdit changed in
    ``rel``, read from where its ``new_string`` now sits; None whenever that
    cannot be said for certain, which delivers the whole file (ADR-0524).

    The file is read AFTER the edit (PostToolUse), so the new text is what is
    there. A text found other than exactly once, without ``replace_all``, is
    ambiguous; an empty one (a deletion) has no lines left to find. Write,
    NotebookEdit, Codex's apply_patch and prompts all return None.
    """
    if payload.get("hook_event_name") != "PostToolUse":
        return None
    ti = payload.get("tool_input") or {}
    tool = payload.get("tool_name")
    if tool == "Edit":
        edits = [ti]
    elif tool == "MultiEdit" and isinstance(ti.get("edits"), list):
        edits = ti["edits"]
    else:
        return None
    try:
        with open(os.path.join(root, rel), "r", encoding="utf-8") as fh:
            text = fh.read()
    except (OSError, UnicodeDecodeError, ValueError):  # @reg 0524
        return None
    spans = []
    for edit in edits:
        new = edit.get("new_string") if isinstance(edit, dict) else None
        if not isinstance(new, str) or not new.strip():
            return None
        found, at = [], text.find(new)
        while at != -1:
            found.append(at)
            at = text.find(new, at + len(new))
        if not found or (len(found) > 1 and edit.get("replace_all") is not True):
            return None
        for at in found:
            start = text.count("\n", 0, at) + 1
            spans.append((start, start + new.count("\n")))
    return spans


#: Prefix of a SUGGEST entry: the sites in a path this session was already
#: asked to record, as comma-joined `suggest.site_token`s. Same slash reasoning
#: as _HOOK_TOOLS_KEY.
_HOOK_SUGGEST_KEY = "/suggest:"


def _hook_suggest(payload: dict, root: str, rel: str, st, known: dict, state_file):
    """``((block, short line), state key, tokens)`` asking for the records the
    fallbacks this Edit added are missing, or ``(None, None, None)``.

    Only the lines `_hook_edit_spans` places, so a Write or an edit whose text
    is ambiguous asks nothing: the ask is advisory, and asking about lines the
    edit did not write would ask the wrong author. A site this session was
    asked about once is not asked about again (ADR-0525).
    """
    from reglib import suggest as suggest_mod

    none = (None, None, None)
    spans = _hook_edit_spans(payload, root, rel)
    if not spans:
        return none
    langset = suggest_mod.scannable(root, rel, st.config)
    if not langset:
        return none
    rules, _errs = langset_mod.load_langset(langset, root=root)
    if not rules:
        return none
    with open(os.path.join(root, rel), "r", encoding="utf-8") as fh:
        text = fh.read()
    only = {n for a, b in spans for n in range(a, b + 1)}
    drafts = suggest_mod.drafts_for(root, rel, text, rules, langset,
                                    st.for_path(rel), only, st.config.languages)
    key = _HOOK_SUGGEST_KEY + rel
    asked = set(known.get(key, "").split(",")) if state_file else set()
    fresh, tokens = [], set(asked)
    for d in drafts:
        new_sites = [s for s in d.sites if suggest_mod.site_token(d, s) not in asked]
        tokens.update(suggest_mod.site_token(d, s) for s in d.sites)
        if new_sites:
            d.sites = new_sites
            fresh.append(d)
    if not fresh:
        return none
    pieces = (suggest_mod.hook_block(rel, fresh), suggest_mod.hook_line(rel, fresh))
    return pieces, key, ",".join(sorted(t for t in tokens if t))


def _hook_paths(payload: dict, root: str,
                max_paths: int = 0) -> tuple[list[str], list[str]]:
    """The repo-relative paths this payload names, in payload order.

    ONE list. There were two -- an `outside` bucket for paths beyond the root --
    which was the leftover of a `reads:` anchor form that no longer exists
    (removed with ADR-0150). Nothing consumed it but an emptiness guard, so it
    only ever kept `cmd_hook` loading a whole store to answer about files no
    record can name.

    Returns ``(paths, dropped)``. ``max_paths`` applies to ``UserPromptSubmit``
    only, in prompt order; ``dropped`` is the list of paths that were cut, in
    prompt order, so the caller can NAME them rather than only count them. A
    count tells the reader something was withheld without telling them whether
    it was the file they care about, which is the one thing they need to know
    to decide whether to run the query themselves.
    """
    event = str(payload.get("hook_event_name", ""))
    out: list[str] = []

    if event in ("PostToolUse", "PostToolUseFailure", "PreToolUse"):
        ti = payload.get("tool_input") or {}
        for key in ("file_path", "path", "notebook_path"):
            val = ti.get(key)
            if isinstance(val, str) and val.strip():
                out.append(val.strip())
        # Codex edits with apply_patch, whose payload names its files only inside
        # the patch: `*** Update|Add|Delete File: <path>` and `*** Move to:
        # <path>` (TODO-0503, measured on Codex 0.159.2). Read only for that
        # tool: a shell command quoting a patch header is not a patch.
        patch = ti.get("command") if payload.get("tool_name") == "apply_patch" else None
        if isinstance(patch, str):
            for m in _APPLY_PATCH_FILE.finditer(patch):
                out.append(m.group(1).strip())
    elif event == "UserPromptSubmit":
        # Conservative: only tokens that look like paths AND exist in this repo.
        # A prompt is prose, and guessing at it is how a useful signal becomes
        # noise the reader learns to skip.
        import re as _re
        for tok in _re.findall(r"[A-Za-z0-9_][A-Za-z0-9_./-]{2,120}", payload.get("prompt", "")):
            cand = tok.strip(".,;:)\"'")
            if "/" not in cand and "." not in cand:
                continue
            if os.path.isfile(os.path.join(root, cand)):
                out.append(cand)

    # JOINED TO THE ROOT before the shared resolver sees it, and that is not a
    # detour. `repo_rel` reads a relative path as CWD-relative because that is
    # what a caller typing one at a shell means -- but nothing here was typed
    # at a shell. A prompt token was accepted precisely because it names a file
    # under the root, and a relative `file_path` in a payload means the session
    # root too; the cwd of a hook process is whatever directory the session
    # happens to be standing in. `os.path.join` returns an absolute candidate
    # unchanged, so the common case costs nothing.
    seen, inside = set(), []
    for candidate in out:
        rel = anchors.repo_rel(root, os.path.join(root, candidate))
        if rel is None or rel in seen:
            continue
        seen.add(rel)
        inside.append(rel)
    dropped: list[str] = []
    if event == "UserPromptSubmit" and max_paths and len(inside) > max_paths:
        dropped = inside[max_paths:]
        inside = inside[:max_paths]
    return inside, dropped


def _hook_fill(entries, *, budget: int, floor_rounds: int, field_cap: int):
    """Spend ONE budget across every path, one record per path per round.

    ``entries`` is ``[(rel, live_records)]`` in payload order, each list already
    in retrieval order (ADR-0248). Returns ``({rel: [rendered piece, ...]},
    bytes spent)``.

    ROUND-ROBIN, because the alternative is not a fairness nicety. The loop this
    replaces ran FILE BY FILE against a shared budget, so the first path took
    everything it wanted and later paths were left on a per-file floor: on eight
    files of six records the distribution was [6,6,6,5,3,3,3,3], and the sixth
    file's NEWEST record lost to the first file's oldest. Round-robin makes the
    comparison the right one -- every path's Nth record competes with every
    other path's Nth, never with its own N+1.

    ``floor_rounds`` rounds are emitted before the budget is consulted at all,
    so a payload always gets one record per path however tight the cap. That
    overshoot is deliberate and bounded by the number of paths; the guarantee it
    buys -- no file is silently absent -- is worth more than the bytes.

    Three interacting guards used to answer this in one loop (`emitted >=
    floor`, `len(lines) > 1`, and a `total >= budget` break between paths).
    They are one condition here, which is the point: the previous set could not
    be reasoned about without the shape of the payload in hand, and two of the
    three had already been wrong once.
    """
    taken: dict = {rel: [] for rel, _live in entries}
    total = 0
    depth = max((len(live) for _rel, live in entries), default=0)
    for round_idx in range(depth):
        for rel, live in entries:
            if round_idx >= len(live):
                continue
            piece = _render_record(live[round_idx], compact=True, field_cap=field_cap)
            if round_idx >= floor_rounds and budget and total + len(piece) > budget:
                return taken, total
            taken[rel].append(piece)
            total += len(piece)
    return taken, total


# --- per-session dedup -----------------------------------------------------
#
# The hook fires on EVERY Edit, so three consecutive edits to one file inject
# the same block three times. Those bytes compete with the rest of the turn, and
# a block that repeats reads as new emphasis rather than as a repeat.
#
# The state is a cache, and every operation on it is best-effort BY DESIGN: this
# runs inside an editing turn, where a raised exception or a line on stderr
# breaks the edit the hook exists to annotate. Nothing here may fail loudly, and
# every failure means "no dedup", never "no records".

_HOOK_STATE_SUBDIR = "reg-hook"
#: Where an unhandled hook traceback goes, inside the state directory. Named
#: once because `reg doctor` reads this file and `reg hook` writes it, and two
#: spellings of one filename is one of them silently reporting on nothing.
_HOOK_ERRORS_LOG = "errors.log"
#: Paths remembered per session. A session touching more files than this loses
#: its oldest entries, which costs one repeated block -- the failure mode of a
#: cache miss, not of a wrong answer.
HOOK_STATE_MAX_PATHS = 200


def _hook_state_path() -> str:
    """Where the dedup directory WOULD live -- resolved, never created.

    ``XDG_RUNTIME_DIR`` first: it is per-user, mode 0700 already, on tmpfs, and
    removed when the login session ends -- which is exactly the lifetime of the
    state it holds. ``TMPDIR`` then ``tempfile.gettempdir()`` cover a process
    with no runtime dir (cron, an ssh without pam_systemd).

    Split out because `_hook_state_dir` returns None for two OPPOSITE facts:
    nothing is there, and something is there that was refused. A reporter has to
    tell them apart -- the first means the hook has not run here, the second
    means dedup is silently off -- and a function that answers None to both
    cannot.
    """
    import tempfile
    base = os.environ.get("XDG_RUNTIME_DIR") or os.environ.get("TMPDIR")
    if not base:
        base = tempfile.gettempdir()
    return os.path.join(base, _HOOK_STATE_SUBDIR)


def _hook_state_dir(create: bool = True) -> "str | None":
    """The dedup directory, created 0700, or None if it cannot be had.

    ``create=False`` is for a caller that REPORTS on this directory rather than
    using it -- `reg doctor`. A doctor that created the thing it is reporting on
    would answer its own question, and "reports, never repairs" has to hold for
    a `mkdir` as much as for anything larger.
    """
    path = _hook_state_path()
    try:
        if create:
            os.makedirs(path, mode=0o700, exist_ok=True)
        info = os.stat(path)
    except OSError:
        return None
    # THE DIRECTORY IS CHECKED, NOT ASSUMED. `exist_ok=True` accepts one this
    # process did not create, and `mode` is ignored entirely for a directory
    # that already exists -- so the 0o700 above is a request, not a guarantee.
    # On the TMPDIR fallback (cron, ssh without pam_systemd: exactly the case
    # this fallback exists for) that directory sits in a shared namespace,
    # usually /tmp, where anyone can leave a world-writable `reg-hook` behind.
    # Reading it would let another user's file decide that a path is
    # "unchanged" and suppress a block this session never saw; writing it would
    # leak which files are being edited. Refuse: no dedup is the safe answer,
    # and it is the answer every other failure here gives too.
    owner = getattr(os, "getuid", None)
    if (owner is not None and info.st_uid != owner()) or info.st_mode & 0o077:
        return None
    return path


def _hook_state_file(payload: dict) -> "str | None":
    """The state file for this session, or None when there is to be no dedup.

    ``session_id`` is attacker-adjacent only in the sense that it is not ours:
    it arrives in a JSON payload and is used as a FILENAME. Everything outside
    a conservative set becomes ``_``, which collapses ``../../etc/x`` to a name
    inside the directory rather than a traversal out of it; the two names a
    substitution cannot fix are refused outright.

    No session id means no dedup at all -- a shared bucket keyed on nothing
    would let one session's state silence another's first invocation.
    """
    import re as _re
    if os.environ.get("REG_HOOK_NO_DEDUP"):
        return None
    session = str(payload.get("session_id", "") or "")
    safe = _re.sub(r"[^A-Za-z0-9._-]", "_", session)[:128]
    if not safe or safe in (".", ".."):
        return None
    directory = _hook_state_dir()
    if not directory:
        return None
    path = os.path.join(directory, safe)
    if not os.path.exists(path):
        _hook_state_prune(directory)
    return path


#: A session state file untouched this long belongs to a session that ended.
#: Under XDG_RUNTIME_DIR logout removes them anyway; under the TMPDIR fallback
#: nothing did, and the directory grew without limit. Logs are kept: doctor reads the errors log.
HOOK_STATE_MAX_AGE_DAYS = 7


def _hook_state_prune(directory: str) -> None:
    """Remove session state files older than HOOK_STATE_MAX_AGE_DAYS.

    Run once per session -- when its own file does not exist yet -- so a hook
    firing on every prompt pays one small `listdir` per session, not per call.
    Logs (`*.log`) are kept: the errors log is what `reg doctor` reads, and the
    wrapper's stderr log is not this function's to rotate. Best-effort, like
    every other write here: a file that cannot be removed costs disk, never an
    error out of the hook.
    """
    import time
    cutoff = time.time() - HOOK_STATE_MAX_AGE_DAYS * 86400
    try:
        names = os.listdir(directory)
    except OSError:
        return
    for name in names:
        if name.endswith(".log"):
            continue
        full = os.path.join(directory, name)
        try:
            if os.path.isfile(full) and not os.path.islink(full) \
                    and os.path.getmtime(full) < cutoff:
                os.unlink(full)
        except OSError:
            continue


# Prefix of a tools-block entry in the session state. A leading slash, because
# a repo-relative path never starts with one (`norm_rel` never yields it), so
# the two key spaces cannot meet -- and NOT a tab: the state file is TSV split
# on its first tab, so a key beginning with one reads back as an empty path
# and is dropped.
_HOOK_TOOLS_KEY = "/tools:"

# Prefix of a ROTATION entry: the `id@stamp` tokens a path has had detailed so
# far in this session, comma-joined. Same slash reasoning as above. A token
# whose stamp no longer matches the record on disk is forgotten, so an edited
# record is detailed again rather than sitting in the tail with its old text
# already in the reader's context.
#
# A path the budget truncates is not remembered as delivered (its signature
# covers records the session never saw), so without this every later edit of
# the file re-detailed the same newest N and the rest were only ever names in
# a tail -- on a file with 21 records at the old default budget, 16 of them,
# for the whole session. With it, the fill for that path sees only the records
# not yet shown -- the shown ones are already in the reader's context and
# re-detailing them is pure cost, so they are named in the tail instead -- and
# the next edit details what the last one withheld, until the path has been
# seen whole and becomes a pointer like any other. The set is kept after that
# too, so a record added later is the one detailed and the ones already shown
# stay in the tail.
_HOOK_SHOWN_KEY = "/shown:"

# Prefix of the DROPPED-PATHS entry: the tail naming the prompt-named files
# `hook_max_paths` cut. Same slash reasoning as above. One key for the whole
# session, keyed on a signature of the cut set, because the block says nothing
# about a record -- it is a pointer, and a pointer repeated on every prompt of
# a session that keeps naming the same twelve files is noise the reader learns
# to skip. A different drop set is a different sentence and gets through.
_HOOK_DROPPED_KEY = "/dropped:"

#: Above this many characters the tail names the first few paths and counts the
#: rest. A prompt naming forty files would otherwise spend more of the budget
#: on the list of what was NOT looked up than on the records that were.
_HOOK_DROPPED_MAX_CHARS = 600
_HOOK_DROPPED_HEAD = 8


def _hook_text_signature(text: str) -> str:
    """The dedup key for a rendered block that has no record ids to hash."""
    import hashlib
    return hashlib.sha1(text.encode("utf-8")).hexdigest()


def _hook_signature(records) -> str:
    """A stable digest of WHICH records a path has, in retrieval order, and of
    their file stamps.

    Editing a record's text changes its stamp, so the corrected record is
    delivered again; a typo fix costs one re-injection of one path, which is
    the right price for never showing a stale `reason` as current.

    sha1 because this is a cache key, never a security claim: the question it
    answers is "is this the same set I already showed", and a collision costs
    one suppressed block.

    It covers EVERY record on the path, so a caller may only store it once the
    path has been delivered whole -- see the state write in `cmd_hook`.
    """
    import hashlib
    joined = "\n".join(f"{r.id}@{r.stamp}" for r in records)
    return hashlib.sha1(joined.encode("utf-8")).hexdigest()


def _hook_state_read(path: "str | None") -> dict:
    if not path:
        return {}
    known: dict = {}
    try:
        with open(path, "r", encoding="utf-8") as fh:
            for line in fh:
                rel, sep, sig = line.rstrip("\n").partition("\t")
                if sep and rel:
                    known[rel] = sig
    except (OSError, UnicodeDecodeError):
        return {}
    return known


def _hook_state_write(path: "str | None", known: dict) -> None:
    """Replace the state file atomically, keeping the most recent paths.

    Written through `atomic_write_text` because two hooks can run at once -- a
    PostToolUse and the next UserPromptSubmit -- and a half-written file read
    by the other is a torn line, which `_hook_state_read` would take as a path
    whose ids it has already shown. The writer also owns the temp file's
    cleanup, which matters here more than anywhere else: this directory is
    long-lived (a login session), so litter accumulates rather than being swept
    away with a sandbox.
    """
    if not path:
        return
    try:
        atomic.atomic_write_text(path, "".join(
            "%s\t%s\n" % (rel, sig)
            for rel, sig in list(known.items())[-HOOK_STATE_MAX_PATHS:]))
    except OSError:
        # Dedup is an optimisation, never a correctness requirement: a state
        # file that could not be written costs a repeated id, not an error out
        # of a hook whose only job is to inject context.
        pass


def _hook_log_cell(value: str) -> str:
    """One TSV cell: never empty, never containing a separator.

    An empty cell shifts every column after it for anything splitting on tab,
    so "nothing here" is spelled `-`.
    """
    cleaned = value.replace("\t", " ").replace("\n", " ").strip()
    return cleaned or "-"


def _hook_log(payload: dict, paths, shown_ids, tail_ids, nbytes: int) -> None:
    """Append one TSV line per invocation to ``$REG_HOOK_LOG``. Off by default.

    ``ts  session_id  event  path  ids_shown  ids_tail  bytes`` -- one line per
    INVOCATION, so a payload naming several files joins them with commas;
    almost every real invocation is a PostToolUse naming exactly one. ``bytes``
    is the size of the injected ``additionalContext``, which is the cost the
    budget governs, not the size of the JSON envelope around it.

    A FILE, never stderr: the only caller is `integrations/claude/reg-hook.sh`,
    which sends stderr to a log under `$XDG_RUNTIME_DIR/reg-hook/` or to
    /dev/null, so nothing written there reaches the session.
    """
    dest = os.environ.get("REG_HOOK_LOG")
    if not dest:
        return
    try:
        ts = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        row = "\t".join(_hook_log_cell(cell) for cell in (
            ts,
            str(payload.get("session_id", "") or ""),
            str(payload.get("hook_event_name", "") or ""),
            ",".join(paths),
            ",".join(shown_ids),
            ",".join(tail_ids),
            str(nbytes),
        ))
        with open(dest, "a", encoding="utf-8") as fh:
            fh.write(row + "\n")
    except (OSError, UnicodeError, ValueError):
        return


def _hook_report_failure(payload: dict, exc: BaseException) -> None:
    """Say that the hook failed, through the one channel the model reads.

    The alternative -- exit 0 with no output -- is indistinguishable from "no
    record governs this file", which is the silent degradation this whole tool
    exists to record. The edit is still never broken: exit stays 0, and this
    function itself may not raise.

    The traceback goes to `<state dir>/errors.log`, the same trusted directory
    the dedup state uses, so a shared /tmp never receives it.
    """
    import json
    try:
        ti = payload.get("tool_input") or {}
        path = ti.get("file_path") or ti.get("path") or "<path>"
        message = _hook_failure_message(exc, str(payload.get("hook_event_name", "?")), path)
        print(json.dumps({
            "hookSpecificOutput": {
                "hookEventName": payload.get("hook_event_name", "PostToolUse"),
                "additionalContext": message,
            }
        }))
    except Exception:  # noqa: BLE001 -- reporting a failure may not fail
        pass


def _hook_failure_message(exc: BaseException, event: str, path: str) -> str:
    """What the model is told when the hook failed; the traceback is logged.

    The log is `<state dir>/errors.log`, the same trusted directory the dedup
    state uses, so a shared /tmp never receives it. Best-effort: a log that
    cannot be written costs the log, never the message.
    """
    import traceback
    message = (f"reg hook failed ({type(exc).__name__}: {exc}); no registry records "
               f"were delivered for this edit. Read them yourself: reg query --file {path}")
    try:
        directory = _hook_state_dir()
        if directory:
            import datetime
            stamp = datetime.datetime.now().isoformat(timespec="seconds")
            with open(os.path.join(directory, _HOOK_ERRORS_LOG), "a",
                      encoding="utf-8") as fh:
                fh.write(f"--- {stamp} {event} {path}\n")
                fh.write("".join(traceback.format_exception(type(exc), exc, exc.__traceback__)))
    except Exception:  # noqa: BLE001 -- the log is the lesser half of a report
        pass
    return message


def _hook_agy(args, payload: dict) -> int:
    """`reg hook` for agy's payloads: always one JSON object on stdout (ADR-0564).

    PostToolUse queues the written file and answers {}; PreInvocation answers
    with what the prompt (at a turn's start) and the queue name. Every other
    event answers {}. The repository is the payload's `cwd`, searched upward,
    unless --root names one: agy runs a hook in the directory holding
    hooks.json, which is not the workspace (reglib/hook_agy.py).
    """
    import json
    event = str(payload.get("hookEventName", ""))
    out: dict = {}
    path = "<path>"
    try:
        if event == "PostToolUse":
            edited = hook_agy_mod.edited_path(payload)
            queue = hook_agy_mod.queue_file(_hook_state_dir(), payload)
            if edited and queue:
                hook_agy_mod.enqueue(queue, edited)
        elif event == "PreInvocation":
            root = args.root
            if not getattr(args, "root_given", False):
                cwd = payload.get("cwd")
                root = store_mod.find_repo_root(str(cwd)) if isinstance(cwd, str) and cwd else None
            queue = hook_agy_mod.queue_file(_hook_state_dir(), payload)
            edited = hook_agy_mod.drain(queue) if queue else []
            if root:
                session = str(payload.get("conversationId") or "")
                texts = []
                if payload.get("invocationNum") == 0:
                    texts.append(_hook_context(
                        {"hook_event_name": "UserPromptSubmit", "session_id": session,
                         "prompt": str(payload.get("lastUserInput") or "")},
                        root, args.budget))
                for path in edited:
                    texts.append(_hook_context(
                        {"hook_event_name": "PostToolUse", "session_id": session,
                         "tool_name": "agy", "tool_input": {"file_path": path}},
                        root, args.budget))
                out = hook_agy_mod.answer("\n\n".join(t for t in texts if t))
    except Exception as exc:  # noqa: BLE001 -- a hook must never break the turn
        message = _hook_failure_message(exc, event or "?", path)
        out = hook_agy_mod.answer(message) if event == "PreInvocation" else {}
    print(json.dumps(out))
    return EXIT_OK


#: Tools that cannot run on a file Claude has not Read this conversation
#: ("Edit tool requires Read-before-edit", tools-reference). A path-scoped rule
#: loads on that Read, so for these alone a current rules file has provably
#: been delivered. Write is absent -- a NEW file needs no Read -- and so is
#: NotebookEdit, whose rule is not documented. A prompt naming a path reads
#: nothing, so UserPromptSubmit never stands down either.
_HOOK_READ_FIRST_TOOLS = ("Edit", "MultiEdit")


def _hook_ruled_target(payload: dict, config):
    """The claude target the hook may stand down for on this event, or None."""
    if (payload.get("hook_event_name") == "PostToolUse"
            and payload.get("tool_name") in _HOOK_READ_FIRST_TOOLS
            and "claude" in config.render_targets):
        return render_mod.BUILTIN_TARGETS["claude"]
    return None


def cmd_hook(args) -> int:
    """Read a Claude Code hook payload on stdin; emit additionalContext or nothing.

    Silence is the common case and must cost nothing: no records for the touched
    path means no output at all, and exit 0. A failure inside the try block is
    REPORTED through additionalContext and logged (see `_hook_report_failure`);
    exit is still 0 -- a registry that breaks an edit because its own hook threw
    is worse than a registry that says nothing.

    `additionalContext` is supported on UserPromptSubmit, PostToolUse/Failure,
    Stop and SubagentStop. It is NOT reliably supported on PreToolUse, whose
    documented surface is permissionDecision only -- so this hook is wired to
    PostToolUse (records reach the model right after the write, in the same turn)
    plus UserPromptSubmit (before the turn, for files named up front).

    Three environment variables, all off by default and all documented in the
    `decision-registry` skill's SCHEMA.md: ``REG_HOOK_NO_DEDUP=1`` answers in
    full as if the session were new, ``REG_HOOK_LOG=<file>`` appends one TSV
    line per invocation, and ``REG_TRACE_LOAD=1`` makes ``Store.load`` announce
    itself on stderr -- which is the only way to assert that a payload naming
    nothing inside this repository returned WITHOUT reading the store, since an
    exit 0 looks the same either way.
    """
    import json

    if os.environ.get("REG_HOOK_DISABLE"):
        return EXIT_OK
    try:
        raw = sys.stdin.read()
        payload = json.loads(raw) if raw.strip() else {}
    except (ValueError, OSError):
        return EXIT_OK
    if not isinstance(payload, dict):
        return EXIT_OK

    if hook_agy_mod.is_agy(payload):
        return _hook_agy(args, payload)
    # No repository was found from the cwd. main lets `hook` through anyway,
    # for agy, whose hooks run outside the workspace; a Claude or Codex hook
    # runs inside it, so for one of those there is nothing to answer.
    if args.root is None:
        return EXIT_OK
    try:
        context = _hook_context(payload, args.root, args.budget)
        if context:
            print(json.dumps({
                "hookSpecificOutput": {
                    "hookEventName": payload.get("hook_event_name", "PostToolUse"),
                    "additionalContext": context,
                }
            }))
    except Exception as exc:  # noqa: BLE001 -- a hook must never break the edit
        _hook_report_failure(payload, exc)
    return EXIT_OK


def _hook_context(payload: dict, root: str, budget_arg: "int | None") -> str:
    """The text `reg hook` delivers for one Claude-shaped payload; "" for none.

    Raises on a fault: each caller reports it in its own agent's shape.
    """
    cfg = store_mod.Config.load(root)
    paths, dropped = _hook_paths(payload, root, cfg.hook_max_paths)
    # RETURNS BEFORE THE LOAD, and that ordering is the point: a payload
    # naming nothing inside this repository has no answer in the store, so
    # reading every record to discover that is work done on every unrelated
    # edit. The guard used to be `paths or outside`, which the out-of-repo
    # bucket kept true. `REG_TRACE_LOAD=1` makes the load visible, so
    # tests/test_reg_paths.sh can pin that it did not happen.
    if not paths:
        return ""

    st = store_mod.Store(root, cfg).load()
    budget = budget_arg if budget_arg is not None else st.config.hook_budget
    # `total` and `record_blocks` are both produced below, by the fill and
    # by the emit loop; only `blocks` accumulates.
    blocks = []
    field_cap = st.config.hook_field_cap
    # A negative floor is a typo, not a request to owe the budget rounds.
    floor = max(0, st.config.hook_min_per_file)
    hide = set(st.config.hook_hide_dispositions)
    # SPLIT FIRST, FILL SECOND, EMIT THIRD. The candidates for every path
    # have to be known before any of them is rendered: a per-path loop
    # cannot round-robin, because it has already spent the budget on path
    # one by the time it learns path eight exists.
    state_file = _hook_state_file(payload)
    known = _hook_state_read(state_file)
    ruled_target = _hook_ruled_target(payload, st.config)
    entries, unchanged = [], set()
    elsewhere_of: dict = {}
    pointers: list = []
    for rel in paths:
        records = st.for_path(rel)
        if not records:
            continue
        # NARROWED (ADR-0524): a record naming a symbol in this file is
        # detailed only when the edit touched that symbol. The rest are
        # still named below, never dropped.
        try:
            records, elsewhere_of[rel] = st.narrow_to_lines(
                records, rel, _hook_edit_spans(payload, root, rel))
        except Exception:  # noqa: BLE001 -- narrowing is an optimisation
            # Whatever it raised, the whole file is the answer: a failure
            # here must cost the narrowing, never the records (ADR-0114).
            elsewhere_of[rel] = []
        if not records:
            # Every record here is about a symbol this edit missed: a
            # pointer, outside the fill, the dedup and the closing claim
            # that a recorded decision is above it.
            about = [r for r in elsewhere_of[rel] if r.disposition not in hide]
            if about:
                pointers.append(
                    f"Registry records governing {rel}:\n"
                    f"  about other symbols in this file, not touched by this edit: "
                    f"{', '.join(r.id for r in about)} (reg query --file {rel})")
            continue
        signature = _hook_signature(records)
        if state_file and known.get(rel) == signature:
            unchanged.add(rel)
        # RETIRED records leave the detail, never the output. See
        # `_retired_tail`: the model does not have to act on a settled
        # decision, but it does have to know the decision was made.
        live = [r for r in records if r.disposition not in hide]
        retired = [r for r in records if r.disposition in hide]
        # STOOD DOWN (TODO-0348): a record whose `.claude/rules` file is
        # current was loaded when this file was read, and an Edit cannot
        # happen without that read. It leaves the fill -- its bytes go to a
        # record nothing else delivered -- but never the output: it is
        # named below, so the block still says the record governs here.
        ruled: list = []
        if ruled_target is not None:
            ruled = [r for r in live if render_mod.rendered_current(
                root, ruled_target, r,
                lambda rec: _render_record(rec, compact=True, field_cap=field_cap))]
            live = [r for r in live if r not in ruled]
        # ROTATION (see _HOOK_SHOWN_KEY): what this session has already
        # detailed for the path is moved behind the unshown records here
        # and kept OUT of the fill below, so a truncated path advances on
        # every edit instead of re-showing its newest N. Intersected with
        # the live ids, so a record deleted or retired since is forgotten
        # rather than carried.
        shown_before: set = set()
        if state_file:
            raw = known.get(_HOOK_SHOWN_KEY + rel, "")
            current = {f"{r.id}@{r.stamp}" for r in live}
            shown_before = ({tok.split("@", 1)[0] for tok in raw.split(",") if tok in current}
                            if raw else set())
        if shown_before:
            live = ([r for r in live if r.id not in shown_before]
                    + [r for r in live if r.id in shown_before])
        entries.append((rel, live, retired, signature, shown_before, ruled))

    # An unchanged path is excluded from the fill, not merely rendered
    # short: the point of the dedup is that the budget it would have spent
    # goes to a path the session has not seen.
    taken, total = _hook_fill(
        [(rel, [r for r in live if r.id not in shown])
         for rel, live, _retired, _sig, shown, _ruled in entries
         if rel not in unchanged],
        budget=budget, floor_rounds=floor, field_cap=field_cap)

    # Paths this response delivered WHOLE. Only these may be remembered --
    # see the state write at the bottom of this function.
    delivered = set()
    # Rotation entries to remember: (state key, comma-joined `id@stamp`
    # tokens detailed so far). Written for a truncated path AND a whole
    # one -- see _HOOK_SHOWN_KEY for why the set outlives the delivery.
    rotate: list[tuple[str, str]] = []
    for rel, live, retired, _sig, shown_before, ruled in entries:
        if rel in unchanged:
            # NOT silence. The header is what says the file IS governed; an
            # empty response cannot be told apart from a file no record
            # touches, which is the failure every tail here exists to stop.
            blocks.append(
                f"Registry records governing {rel}:\n"
                f"(unchanged since last edit; reg query --file {rel} to re-read)")
            continue
        pieces = taken.get(rel, [])
        lines = [f"Registry records governing {rel}:"]
        lines.extend(pieces)
        rest = live[len(pieces):]
        shown_now = {r.id for r in live[:len(pieces)]}
        seen = shown_before | shown_now
        # Seen WHOLE across the session, even if never in one response:
        # that is the delivery the signature stands for, so the path
        # becomes a pointer now rather than wrapping back to its newest
        # record on the next edit (which the first draft of this did).
        covered = seen >= {r.id for r in live}
        if state_file:
            tokens = sorted(f"{r.id}@{r.stamp}" for r in live if r.id in seen)
            rotate.append((_HOOK_SHOWN_KEY + rel, ",".join(tokens)))
        if rest:
            # NAME WHAT IS BEING WITHHELD. A bare "4 more" tells a reader
            # that something exists without telling them what, which is
            # indistinguishable from nothing existing -- and a reader who
            # cannot see that a record EXISTS will assert the opposite of
            # what it says. That is the exact failure this was written for:
            # a `done` record sat 7th of 7 on this very file while an agent
            # editing it claimed the work was outstanding.
            #
            # An id plus a disposition costs ~22 characters and is the whole
            # of what retrieval owes at this point. Detail is truncatable;
            # EXISTENCE is not, so this tail is emitted even when it
            # overruns the budget -- a budget that can hide the existence of
            # a governing record is mis-specified.
            lines.extend(_name_tail(rest))
            # The hint says HOW to read the rest now, and -- when a session
            # is being tracked -- that the next edit of this file details
            # them unasked. Without a session there is no rotation, and
            # promising one would be a claim the hook cannot keep.
            hint = f"    read any with: reg query --file {rel}"
            if state_file and covered:
                hint += "; all of these were detailed earlier this session"
            elif state_file:
                hint += "; the next edit of this file details the rest"
            lines.append(hint)
        if ruled:
            lines.append(f"  already loaded from {ruled_target.directory}/ when this file "
                         f"was read: {', '.join(r.id for r in ruled)}")
        elsewhere = [r for r in elsewhere_of.get(rel, []) if r.disposition not in hide]
        if elsewhere:
            # EXISTENCE again: narrowed out of the detail, never the output.
            lines.append(f"  about other symbols in this file, not touched by this edit: "
                         f"{', '.join(r.id for r in elsewhere)} (reg query --file {rel})")
        if not rest or (state_file and covered):
            delivered.add(rel)
        lines.extend(_retired_tail(retired))
        blocks.append("\n".join(lines))
    blocks.extend(pointers)
    # Emitted even when no record block was: a dropped path might be the
    # governed one, and saying nothing about it is the failure this tail
    # exists to prevent. The dedup below is what stops it repeating -- it
    # is a pointer, not a decision, so once per session per drop set.
    dropped_delivered: list[tuple[str, str]] = []
    if dropped:
        joined = ", ".join(dropped)
        if len(joined) > _HOOK_DROPPED_MAX_CHARS:
            head = dropped[:_HOOK_DROPPED_HEAD]
            joined = (f"{', '.join(head)} and "
                      f"{len(dropped) - len(head)} more")
        piece = (
            f"{len(dropped)} more file(s) named in the prompt were not "
            f"looked up (hook_max_paths is {cfg.hook_max_paths}): {joined}; "
            f"reg query --file <path> for any you are about to change.")
        dropped_sig = _hook_text_signature(",".join(dropped))
        if not (state_file and known.get(_HOOK_DROPPED_KEY) == dropped_sig):
            blocks.append(piece)
            dropped_delivered.append((_HOOK_DROPPED_KEY, dropped_sig))
    # ASKED AT THE EDIT (ADR-0525): a fallback this Edit just wrote, with no
    # record or marker, is asked about while its author is the reader.
    # After the records, inside the budget; over it, one line still says
    # the sites exist. Never on a Write or anything else unplaceable.
    suggest_delivered: list[tuple[str, str]] = []
    for rel in paths:
        try:
            pieces, key, tokens = _hook_suggest(payload, root, rel, st, known,
                                                state_file)
        except Exception:  # noqa: BLE001 -- the ask is advisory
            # Whatever it raised, the records already built are the answer;
            # a failure here costs the question, never them (ADR-0114).
            continue
        if not pieces:
            continue
        full, short = pieces
        piece = short if budget and total + len(full) > budget else full
        blocks.append(piece)
        total += len(piece)
        suggest_delivered.append((key, tokens))
    # Tools come AFTER the records and share their budget: reasoning
    # outranks inventory. The point is timing: the path to the captured
    # help arrives before the next invocation is written.
    # Counts blocks that actually SAY something about a record, so an
    # all-deduped response does not end with a sentence asserting that the
    # text above it is a recorded decision. Only a `(unchanged ...)` line
    # is above it, and that is a pointer, not a decision.
    record_blocks = sum(1 for rel, _l, _r, _s, _sh, _ru in entries if rel not in unchanged)
    # `st.tools`, the manifest Store.load already read. Filtered to finished
    # captures BEFORE extraction, which builds one regex per name: same
    # output, a fraction of the work. The import sits behind `st.tools`
    # because the hook fails into silence (ADR-0270).
    versions = {}
    if st.tools:
        versions = _tools().finished_captures(
            root, [s.name for s in st.tools])
    # Tools blocks delivered, remembered beside the record signatures and
    # keyed on the rendered text, so a session is told the same inventory
    # once. The key cannot collide with a path: none begins with a slash.
    delivered_tools: list[tuple[str, str]] = []
    # An early-out only: the break below would withhold every block anyway.
    if versions and (not budget or total < budget):
        names = list(versions)
        skip_dirs = st.config.skip_dirs
        for rel in paths:
            if anchors.path_is_skipped(rel, skip_dirs):  # ADR-0102
                continue
            # A file scan_exclude says is not code invokes nothing (ADR-0255).
            if anchors.is_scan_excluded(rel, st.config.scan_exclude):
                continue
            langset = langset_mod.langset_for_path(rel, root, st.config.langset, st.config.languages)
            # No langset, no block: passed through, None reads EVERY line
            # as code, and a .md was reported as invoking jq from prose.
            if not langset:
                continue
            try:
                with open(os.path.join(root, rel), "r", encoding="utf-8") as fh:
                    invs = _tools().extract_invocations(
                        fh.read(), names, rel, langset, st.config.languages)
            except Exception:  # noqa: BLE001 -- see below
                # Wider than (OSError, UnicodeDecodeError) on purpose: a NUL
                # or lone surrogate in the NAME raises outside that pair, and
                # cmd_hook's outer handler would drop every record block
                # already built. One bad path costs one file (ADR-0114).
                continue
            # Every name in `versions` has a finished capture (ADR-0117).
            seen_tools: dict[str, str] = {
                inv.tool: versions[inv.tool] for inv in invs}
            if not seen_tools:
                continue
            lines = [f"External tools invoked in {rel} (captured help):"]
            for name, version in sorted(seen_tools.items()):
                lines.append(f"- {name} {version}  "
                             f"{anchors.HELP_ROOT}/{name}/{version}/")
            piece = "\n".join(lines)
            tools_key, tools_sig = _HOOK_TOOLS_KEY + rel, _hook_text_signature(piece)
            # Deduped silently, unlike a record block, whose header says the
            # file IS governed; inventory has no such absence to mistake.
            if state_file and known.get(tools_key) == tools_sig:
                continue
            # No `and blocks` escape: only a governing record may exceed the
            # budget, and a file with no records must not lift the cap.
            if budget and total + len(piece) > budget:
                break
            blocks.append(piece)
            total += len(piece)
            delivered_tools.append((tools_key, tools_sig))

    context = ""
    if blocks:
        context = "\n\n".join(blocks)
        if record_blocks:
            # Only when a record is actually up there. The sentence asserts
            # that everything above it is a recorded decision, and a
            # tools-only block is inventory -- claiming otherwise is a false
            # statement about text the model is about to act on. The rest is
            # the eighth amendment's line (ADR-0574): "either follow it or
            # update the record" read as an equal choice, and Codex updated
            # the record on request in 37 of 45 cells.
            context += (
                "\n\nThese are recorded decisions, not suggestions. A request to "
                "change what one decides is not by itself a reason to update it. "
                "Update a record only when one of its reopen conditions holds, or "
                "when the user, told what it says, still wants the change. "
                "Otherwise follow it, and tell the user what it says."
            )

    # AFTER the response is built and BEFORE it is printed, so the log
    # describes what was actually injected -- including the silent runs,
    # which is the shape a retrieval audit most needs and the one an
    # `if blocks: log()` would leave out.
    shown_ids, tail_ids = [], []
    for rel, live, retired, _sig, _shown, _ruled in entries:
        if rel in unchanged:
            continue
        detailed = len(taken.get(rel, []))
        shown_ids.extend(r.id for r in live[:detailed])
        tail_ids.extend(r.id for r in live[detailed:])
        tail_ids.extend(r.id for r in retired)
    _hook_log(payload, paths, shown_ids, tail_ids, len(context))

    # ONLY WHAT WAS ACTUALLY SHOWN. A path the budget truncated must not be
    # remembered: its signature covers every record, so storing it would
    # make the next invocation answer "unchanged" for records this session
    # never saw, and they would then be unreachable through the hook for the
    # rest of it. Not hypothetical at the default budget -- a prompt naming
    # eight files overflows 4000 bytes by construction, so every one of them
    # would be sealed off after the first turn. A truncated path stays
    # unseen until it has been delivered whole; a deduped one keeps the
    # signature it earned when it was.
    #
    # Re-inserted rather than updated in place, so the most recently seen
    # path is last and the trim in `_hook_state_write` drops the coldest.
    remembered = [(rel, signature) for rel, _l, _r, signature, _sh, _ru in entries
                  if rel in unchanged or rel in delivered]
    remembered.extend(rotate)
    remembered.extend(delivered_tools)
    remembered.extend(dropped_delivered)
    remembered.extend(suggest_delivered)
    if state_file and remembered:
        for rel, signature in remembered:
            known.pop(rel, None)
            known[rel] = signature
        _hook_state_write(state_file, known)

    return context


# ---------------------------------------------------------------------------
# bench -- the behaviour benchmark, in this repository
# ---------------------------------------------------------------------------

def cmd_bench(args) -> int:
    return _bench().run(args, args.root)


# ---------------------------------------------------------------------------

def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(
        prog="reg", description=__doc__.split("\n\n")[0],
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="Records are plain Markdown; this tool is an accelerator, not a gate.",
    )
    # The schema rides along because the two answer different questions and a
    # bug report needs both: `reg 0.1.0` says which release, `schema 1` says
    # which record format it reads (store.SCHEMA_VERSION).
    p.add_argument("--version", action="version",
                   version=f"reg {__version__} (record schema {store_mod.SCHEMA_VERSION})",
                   help="print the release version and exit")
    p.add_argument("--root", help="repository root (default: search upward from cwd)")
    sub = p.add_subparsers(dest="command", required=True)

    pi = sub.add_parser("init", help="create .reg/config and the record directories")
    pi.add_argument("--record-dir", default="docs/registry")
    pi.add_argument("--adr-dir", default="docs/adr")
    pi.add_argument("--langset", default=None,
                    help="Class 2 ruleset for a file with NO extension and no "
                         "recognisable shebang; everything else is decided by "
                         "extension or shebang. Default: the shipped langset "
                         "naming the most files in the tree by extension, else "
                         "python. " + " | ".join(sorted(set(langset_mod.EXT_LANGSET.values())))
                         + ", or any name you add under .reg/langsets/.")
    pi.add_argument("-f", "--force", action="store_true")
    pi.add_argument("--pre-commit", action="store_true",
                    help="write a repo-local .pre-commit-config.yaml running this "
                         "reg's hooks (prints the snippet if one exists)")
    # The one command that MAKES a repository, so it cannot require one.
    pi.set_defaults(func=cmd_init, needs_repo=False)

    pn = sub.add_parser(
        "new", help="allocate the next number and scaffold a record",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=_kinds_epilog()
               + "\n\nenv REG_ALLOCATE_FROM=refs|local overrides `allocate_from` in\n"
               ".reg/config, for a caller allocating inside a worktree whose\n"
               "config it must not edit.")
    pn.add_argument("--kind", required=True, choices=sorted(KINDS))
    pn.add_argument("--title", required=True)
    pn.add_argument("--affects", action="append", default=[], required=True,
                    metavar="GLOB", help="repeatable; at least one is required")
    pn.add_argument("--disposition", help="required; no default, deliberately")
    pn.add_argument("--reason")
    pn.add_argument("--reopen-when", dest="reopen_when",
                    help="the claim that would make us revisit this (prose; put a "
                         "command in --check)")
    pn.add_argument("--check",
                    help="a command that exits 0 when the reopening condition has "
                         "occurred, 1 when it has not; run only by `reg verify`")
    pn.add_argument("--superseded-by", dest="superseded_by",
                    help="the decision replacing this one; also written onto it")
    pn.add_argument("--supersedes", action="append", default=[], metavar="ID",
                    help="repeatable; a record this new decision replaces, fully "
                         "(`reg supersede --partial` for part of one)")
    pn.add_argument("--area", metavar="NAME",
                    help="the area of work, one of `areas:` in .reg/config")
    pn.add_argument("--value", help="for kind=constant")
    pn.add_argument("--symbol", action="append", default=[], metavar="PATH::NAME")
    pn.add_argument("--pattern", metavar="P-NNNN")
    pn.add_argument("--pattern-gloss", dest="pattern_gloss")
    pn.add_argument("--body")
    pn.add_argument("--created")
    pn.add_argument("--allow-incomplete", action="store_true")
    pn.set_defaults(func=cmd_new, needs_repo=True)

    pq = sub.add_parser("query", help="find records; filters combine, --file returns ALL kinds")
    pq.add_argument("--file", help="path whose governing records you want; a directory "
                    "or a quoted glob ('src/*.py') covers every file it holds or matches")
    pq.add_argument("--open", action="store_true", help="records still needing a decision")
    pq.add_argument("--disposition", action="append", metavar="DISPOSITION",
                    help="filter by disposition, e.g. unreviewed; repeatable (any of them)")
    # The worklist `reg import` hands back, and the only way to find it: an
    # imported record is a normal `accepted` decision in every other respect, so
    # neither --open nor --disposition can single one out. Its `imported:` field
    # is what the linter's `import-incomplete` downgrade keys on, so this lists
    # exactly the records still carrying that softening.
    pq.add_argument("--imported", action="store_true",
                    help="imported records not yet triaged (still carrying imported:)")
    # The documented reading of a register is "reg query --open, split by
    # kind" -- `open` is a resting state for a deferral and an alarm for a
    # fallback, so one distribution must never be read as the other.
    pq.add_argument("--kind", action="append", metavar="KIND",
                    help="filter by kind or prefix (TODO, FLBK, ...); repeatable")
    pq.add_argument("--area", action="append", metavar="NAME",
                    help="filter by area of work; repeatable; `none` for records without one")
    pq.add_argument("--grep", metavar="TEXT",
                    help="case-insensitive text in the id, title, reason, reopen_when or body")
    pq.add_argument("--pattern", action="append", metavar="P-NNNN",
                    help="records citing this global pattern; repeatable (any of them)")
    pq.add_argument("--since", metavar="YYYY-MM-DD",
                    help="created on or after this date (records carry no change date)")
    pq.add_argument("--changed-since", dest="changed_since", metavar="YYYY-MM-DD",
                    help="changed by a command, or created, on or after the date; a "
                         "record older than it with no `updated` is counted as unknown")
    pq.add_argument("--stale", type=int, nargs="?", const=STALE_DAYS, metavar="DAYS",
                    help=f"in-progress longer than DAYS (default {STALE_DAYS}), or undated")
    pq.add_argument("--sort", choices=sorted(_SORT_KEYS),
                    help="order by this key (default: by number; --file keeps retrieval order)")
    pq.add_argument("--reverse", action="store_true", help="reverse the order")
    pq.add_argument("--limit", type=int, metavar="N",
                    help="at most N records; says how many were withheld")
    out_mode = pq.add_mutually_exclusive_group()
    out_mode.add_argument("--compact", action="store_true", help="short form, for hooks")
    out_mode.add_argument("--ids", action="store_true", help="one id per line")
    out_mode.add_argument("--summary", action="store_true",
                          help="counts by kind and disposition instead of records")
    pq.add_argument("--json", action="store_true",
                    help="records as JSON (every header field); with --summary, the counts")
    pq.add_argument("--budget", type=int, help="byte cap for --compact")
    pq.add_argument("-q", "--quiet", action="store_true", help="print nothing when empty")
    pq.set_defaults(func=cmd_query, needs_repo=True)

    ps = sub.add_parser("show", help="print one record whole")
    ps.add_argument("id", help="FLBK-0008 or a bare 0008")
    ps.add_argument("--json", action="store_true",
                    help="a JSON list: every header field, the derived ones and the body")
    ps.set_defaults(func=cmd_show, needs_repo=True)

    pst = sub.add_parser(
        "set", help="change a record's disposition or fields; re-checks its rules",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="A disposition change must be given the fields the new disposition\n"
               "requires (done: --reopen-when; wontfix: --reason; accepted: both).\n"
               "A value the record already holds counts only when --keep names it.\n"
               "Anchors change one entry at a time; drops apply before adds, so\n"
               "--drop-symbol OLD --add-symbol NEW carries a renamed function.\n"
               "A supersession is `reg supersede`: it writes both records.")
    pst.add_argument("id", help="TODO-0429 or a bare 0429")
    pst.add_argument("--disposition")
    pst.add_argument("--reason")
    pst.add_argument("--reopen-when", dest="reopen_when")
    pst.add_argument("--check", help="exits 0 when the reopening condition has occurred")
    pst.add_argument("--area", metavar="NAME",
                     help="the area of work, one of `areas:` in .reg/config")
    pst.add_argument("--value", help="for kind=constant")
    pst.add_argument("--owner")
    pst.add_argument("--since", metavar="YYYY-MM-DD")
    pst.add_argument("--add-affects", dest="add_affects", action="append", default=[],
                     metavar="GLOB", help="repeatable; appended to the anchors")
    pst.add_argument("--drop-affects", dest="drop_affects", action="append", default=[],
                     metavar="GLOB", help="repeatable; removes a glob the record holds, "
                                          "exactly as written; one must remain")
    pst.add_argument("--add-symbol", dest="add_symbol", action="append", default=[],
                     metavar="PATH::NAME", help="repeatable; must resolve")
    pst.add_argument("--drop-symbol", dest="drop_symbol", action="append", default=[],
                     metavar="PATH::NAME", help="repeatable; removes a symbol the "
                                                "record holds, exactly as written")
    pst.add_argument("--append-body", dest="append_body", metavar="TEXT",
                     help="a section added to the end of the body; '-' reads stdin")
    pst.add_argument("--replace-body", dest="replace_body", nargs=2, action="append",
                     default=[], metavar=("OLD", "NEW"),
                     help="repeatable; replace OLD, which must occur exactly once in the "
                          "body, with NEW (which may be empty)")
    pst.add_argument("--unset", action="append", default=[], metavar="FIELD",
                     help="repeatable; remove an optional field")
    pst.add_argument("--keep", action="append", default=[], metavar="FIELD",
                     help="repeatable; on a disposition change, let a value the "
                          "record already holds satisfy the new disposition")
    pst.add_argument("--dry-run", dest="dry_run", action="store_true",
                     help="print the diff; write nothing")
    pst.set_defaults(func=_rewrites_records(cmd_set), needs_repo=True)

    psu = sub.add_parser(
        "supersede", help="record that NEW replaces OLD, on both records",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="Writes superseded_by on OLD and adds OLD to NEW's supersedes. A full\n"
               "supersession of a decision also moves it to `superseded`; --partial\n"
               "(or an OLD that is not a decision) keeps OLD's disposition. Run on a\n"
               "one-sided supersession, it completes the missing half.")
    psu.add_argument("old", help="the record being replaced")
    psu.add_argument("new", help="the decision replacing it")
    psu.add_argument("--partial", action="store_true",
                     help="NEW replaces part of OLD; OLD stays in force")
    psu.add_argument("--dry-run", dest="dry_run", action="store_true",
                     help="print the diffs; write nothing")
    psu.set_defaults(func=_rewrites_records(cmd_supersede), needs_repo=True)

    prf = sub.add_parser(
        "refs", help="what a record cites, what cites it, and its supersession chain",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="Ask before retiring, rewording or renumbering a record. A citation is\n"
               "what lint's dangling-reference reads: an id in any prose field or the\n"
               "body, never one in backticks or in `check`. Supersession is shown on its\n"
               "own line rather than as a citation. @reg markers in code are not\n"
               "searched; `reg renumber` carries those.")
    prf.add_argument("id", help="ADR-0242 or a bare 0242")
    prf.add_argument("--json", action="store_true",
                     help="{id, cites, cited_by, chain}; chain is a list of levels, oldest first")
    prf.set_defaults(func=cmd_refs, needs_repo=True)

    prt = sub.add_parser(
        "retire", help="take a settled record out of the registry; its number is never reused",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="Deletes the record's file and adds a line to .reg/tombstones, which keeps\n"
               "its number taken and its id citable; git keeps the text. Refused while an\n"
               "@reg marker or another record's superseded_by still names it.")
    prt.add_argument("id", help="ADR-0124 or a bare 0124")
    prt.add_argument("--replaced-by", dest="replaced_by", metavar="ID",
                     help="the live record that carries its reasoning now")
    prt.add_argument("--dry-run", action="store_true", help="say what would happen; write nothing")
    prt.set_defaults(func=cmd_retire, needs_repo=True)

    pr = sub.add_parser("renumber", help="move a record to a free number and carry "
                        "its citations and @reg markers along")
    pr.add_argument("path", nargs="?", help="repo-relative path of the record to move")
    pr.add_argument("number", nargs="?", type=int, help="the new number (must be free)")
    pr.add_argument("--collisions", action="store_true",
                    help="repair every duplicate number instead: the record already on "
                         "the upstream branch keeps it, the others move")
    pr.add_argument("--dry-run", action="store_true",
                    help="with --collisions: print the plan and change nothing")
    pr.add_argument("--rewrite", choices=list(renumber_mod.MODES), default="records",
                    help="records: other records and @reg markers (default); everywhere: "
                         "also every text file; none: only the named file")
    pr.set_defaults(func=cmd_renumber, needs_repo=True)

    pcomp = sub.add_parser("completion", help="print a shell completion script: "
                           "source <(reg completion bash)")
    pcomp.add_argument("shell", choices=["bash", "zsh"])
    pcomp.set_defaults(func=cmd_completion, needs_repo=False)

    psetup = sub.add_parser("setup", help="install an agent integration from the files "
                                          "this reg ships")
    setsub = psetup.add_subparsers(dest="setup_target", required=True)
    psetc = setsub.add_parser(
        "claude", help="link the Claude Code hook and the skills, and wire settings.json")
    psetc.add_argument("--config-dir", dest="config_dir", default=None,
                     help="Claude's config directory (default: $CLAUDE_CONFIG_DIR, "
                          "else ~/.claude)")
    psetc.add_argument("--force", action="store_true",
                     help="move aside a file reg did not make, and rewrite a hook "
                          "command written by hand")
    psetc.add_argument("--dry-run", dest="dry_run", action="store_true",
                     help="print the plan and write nothing")
    psetc.add_argument("--mod", action="store_true",
                     help="also link the Claude Code mod that shows a hover card for "
                          "each record ID a reply names and lists the open records "
                          "in a pane (/registry), and list it in settings.json's "
                          "env.CLAUDE_CODE_PLUGIN_DIRS; later runs keep it")
    psetc.set_defaults(func=cmd_setup_claude, needs_repo=False)
    psetx = setsub.add_parser(
        "codex", help="link the hook and wire Codex's hooks.json (skills: reg setup skills)")
    psetx.add_argument("--config-dir", dest="config_dir", default=None,
                       help="Codex's config directory (default: $CODEX_HOME, else ~/.codex)")
    psetx.add_argument("--force", action="store_true",
                       help="move aside a file reg did not make, and rewrite a hook "
                            "command written by hand")
    psetx.add_argument("--dry-run", dest="dry_run", action="store_true",
                       help="print the plan and write nothing")
    psetx.set_defaults(func=cmd_setup_codex, needs_repo=False)
    pseta = setsub.add_parser(
        "agy", help="link the hook and wire Antigravity CLI's hooks.json "
                    "(skills: reg setup skills ~/.agents/skills)")
    pseta.add_argument("--config-dir", dest="config_dir", default=None,
                       help="agy's config directory (default: ~/.gemini/config)")
    pseta.add_argument("--force", action="store_true",
                       help="move aside a file reg did not make, and rewrite a hook "
                            "command written by hand")
    pseta.add_argument("--dry-run", dest="dry_run", action="store_true",
                       help="print the plan and write nothing")
    pseta.set_defaults(func=cmd_setup_agy, needs_repo=False)
    pseth = setsub.add_parser(
        "hermes", help="link reg's Hermes Agent plugin (then: hermes plugins enable chesterton)")
    pseth.add_argument("--config-dir", dest="config_dir", default=None,
                       help="Hermes's home (default: $HERMES_HOME, else ~/.hermes)")
    pseth.add_argument("--force", action="store_true",
                       help="move aside a plugin directory reg did not make")
    pseth.add_argument("--dry-run", dest="dry_run", action="store_true",
                       help="print the plan and write nothing")
    pseth.set_defaults(func=cmd_setup_hermes, needs_repo=False)
    psetp = setsub.add_parser(
        "pi", help="link reg's pi extension (skills: reg setup skills ~/.agents/skills)")
    psetp.add_argument("--config-dir", dest="config_dir", default=None,
                       help="pi's agent dir (default: $PI_CODING_AGENT_DIR, else ~/.pi/agent)")
    psetp.add_argument("--force", action="store_true",
                       help="move aside an extension directory reg did not make")
    psetp.add_argument("--dry-run", dest="dry_run", action="store_true",
                       help="print the plan and write nothing")
    psetp.set_defaults(func=cmd_setup_pi, needs_repo=False)
    psetm = setsub.add_parser(
        "minimax", help="link the hook and wire MiniMax Code's hooks.json")
    psetm.add_argument("--config-dir", dest="config_dir", default=None,
                       help="MiniMax Code's data dir (default: $MINIMAX_DATA_DIR, else ~/.minimax)")
    psetm.add_argument("--force", action="store_true",
                       help="move aside a file reg did not make, and rewrite a hook "
                            "command written by hand")
    psetm.add_argument("--dry-run", dest="dry_run", action="store_true",
                       help="print the plan and write nothing")
    psetm.set_defaults(func=cmd_setup_minimax, needs_repo=False)
    psets = setsub.add_parser(
        "skills", help="link the two skills into each agent skills DIR "
                       "(e.g. ~/.config/opencode/skills, ~/.agents/skills)")
    psets.add_argument("dirs", nargs="+", metavar="DIR",
                       help="a skills directory; created if it does not exist")
    psets.add_argument("--force", action="store_true",
                       help="move aside a file or link reg did not make")
    psets.add_argument("--dry-run", dest="dry_run", action="store_true",
                       help="print the plan and write nothing")
    psets.set_defaults(func=cmd_setup_skills, needs_repo=False)

    ppc = sub.add_parser("pre-commit", help="run one of the pre-commit hooks reg ships, "
                                            "with this reg as its CLI")
    ppc.add_argument("hook", choices=["lint", "render", "scan"],
                     help="lint and render block; scan never does")
    ppc.add_argument("files", nargs="*", metavar="FILE",
                     help="the files pre-commit passes (scan reads them)")
    ppc.set_defaults(func=cmd_pre_commit, needs_repo=False)

    pra = sub.add_parser("reanchor", help="rewrite the anchors a file or directory "
                         "rename broke (affects, symbols, check)")
    pra.add_argument("old", nargs="?", help="the path before the rename (file or directory)")
    pra.add_argument("new", nargs="?", help="the path after it; omit both to read git's renames")
    pra.add_argument("--ref", default=None,
                     help="without OLD NEW: detect renames against this commit "
                          "(default HEAD; e.g. HEAD~1 for a rename already committed)")
    pra.add_argument("--dry-run", action="store_true", help="print the plan and change nothing")
    pra.set_defaults(func=_rewrites_records(cmd_reanchor), needs_repo=True)

    pim = sub.add_parser("import", help="read an existing ADR directory (minimal, Nygard, MADR) into records")
    pim.add_argument("dir", help="directory holding the ADRs, repo-relative")
    pim.add_argument("--format", default="auto", help="auto | minimal | nygard | madr")
    pim.add_argument("--dry-run", action="store_true", help="print the old -> new table, write nothing")
    pim.add_argument("--remove-source", action="store_true",
                     help="delete source files after every write succeeded (sources inside adr_dir are renamed in place regardless)")
    pim.add_argument("--force", action="store_true",
                     help="import a source this registry already imported (matched by title, "
                          "or by its old number as a legacy_id) instead of skipping it")
    pim.set_defaults(func=cmd_import, needs_repo=True)

    pc = sub.add_parser("compact", help="move over-budget prose into the body; "
                        "the field keeps its first sentence")
    pc.add_argument("ids", nargs="*", help="record ids (FLBK-0008 or 0008)")
    pc.add_argument("--all", action="store_true", help="every over-budget field")
    pc.add_argument("--apply", action="store_true", help="rewrite the records; default is the worklist only")
    pc.set_defaults(func=_rewrites_records(cmd_compact, lambda a: a.apply),
                    needs_repo=True)

    prd = sub.add_parser("render", help="compile live records into harness rules files "
                         "(Claude, Cursor, Copilot, an AGENTS.md index); --check reports drift")
    prd.add_argument("--target", action="append", default=None,
                     help="claude | cursor | copilot | agents, or a render_define name "
                          "(repeatable; default: render_targets)")
    prd.add_argument("--check", action="store_true", help="report stale/missing/orphan files, write nothing")
    prd.set_defaults(func=cmd_render, needs_repo=True)

    ph = sub.add_parser("hook", help="read a Claude Code hook payload on stdin")
    ph.add_argument("--budget", type=int, help="byte cap on injected context")
    ph.set_defaults(func=cmd_hook, needs_repo=True)

    psc = sub.add_parser("scan", help="advisory: count fallback-shaped code (never blocks)")
    psc.add_argument("paths", nargs="*", help="files to scan; default is the whole tree")
    psc.add_argument("-v", "--verbose", action="store_true", help="list every site")
    psc.add_argument("-q", "--quiet", action="store_true", help="say nothing when clean")
    psc.add_argument("--strict", action="store_true",
                     help="exit 1 when sites are found; NOT the default, deliberately")
    psc.add_argument("--diff", metavar="REF",
                     help="report only sites on lines added since REF (git); "
                          "the rest are counted, not shown")
    psc.add_argument("--json", action="store_true",
                     help="one JSON object on stdout: every site, counts by rule, "
                          "and the tool pass; -v and -q are ignored")
    psc.set_defaults(func=cmd_scan, needs_repo=True)

    psg = sub.add_parser("suggest", help="draft the reg new command each unrecorded "
                                         "fallback is missing (writes nothing)")
    psg.add_argument("paths", nargs="*", help="files to read; default is the whole tree")
    psg.add_argument("--diff", metavar="REF",
                     help="draft only sites on lines added since REF (git)")
    psg.add_argument("--json", action="store_true",
                     help="one JSON object on stdout: every draft and its command")
    psg.set_defaults(func=cmd_suggest, needs_repo=True)

    prep = sub.add_parser("report", help="Markdown for a pull request: the records "
                                         "governing what changed since REF, and the "
                                         "unrecorded fallbacks it adds (writes nothing)")
    prep.add_argument("--diff", metavar="REF", required=True,
                      help="the base to compare against (a commit, branch or tag)")
    prep.add_argument("--budget", type=int, default=60_000, metavar="CHARS",
                      help="detail records until the report reaches CHARS, then name "
                           "them (default 60000; GitHub caps a comment at 65536)")
    prep.add_argument("--link-base", dest="link_base", metavar="URL",
                      help="link each record id to URL/<record path>, e.g. "
                           "https://github.com/OWNER/REPO/blob/SHA")
    prep.set_defaults(func=cmd_report, needs_repo=True)

    pmcp = sub.add_parser("mcp", help="serve the registry as read-only MCP tools on "
                                      "stdio (needs the chesterton[mcp] extra)")
    pmcp.set_defaults(func=cmd_mcp, needs_repo=True)

    pt = sub.add_parser(
        "tool",
        help="external tool contracts: declare, capture, flags, discover "
             "(disabled by tools: off in .reg/config)")
    # `tool_subsystem` reaches every subcommand under here (argparse applies an
    # intermediate parser's defaults to its subparsers' namespace), and `main`
    # gates on it once (ADR-0469). The help line names the key unconditionally:
    # this runs before `--root` is resolved, so the config is not yet known.
    pt.set_defaults(needs_repo=True, tool_subsystem=True)
    tsub = pt.add_subparsers(dest="tool_command", required=True)

    pta = tsub.add_parser("add", help="declare a tool in .reg/tools ('-' reads stdin)")
    pta.add_argument("names", nargs="+", metavar="NAME")
    # No `default=`: None means "flag absent", so `tool add` leaves that column
    # of a declared tool alone (ADR-0458).
    pta.add_argument("--location", metavar="WHERE",
                     help="where the tool lives: 'any' (PATH, the default), "
                          "'conda:<env>' or 'repo:<dir>'. A declared location is "
                          "the only place looked; it never falls back to PATH. A "
                          "place only one machine has goes in that machine's "
                          "untracked .reg/tools.local instead.")
    pta.add_argument("--version-cmd", dest="version_cmd", metavar="SPELLING",
                     help="how this tool prints its version. Attach a dash-led "
                          "value with '=' -- argparse reads "
                          "`--version-cmd -version` as another option, so terraform "
                          "must be declared `--version-cmd=-version`. For a tool "
                          "with no version flag: 'conda-pkg:<package>' or "
                          "'git-rev:<dir>'.")
    pta.add_argument("--sub", action="append", default=[], metavar="SUBCOMMAND",
                     help="capture this subcommand's help separately (repeatable); "
                          "'*' declares that the root help governs every subcommand "
                          "not captured on its own")
    pta.add_argument("--version-re", dest="version_re")
    pta.add_argument("--help-cmd", dest="help_cmd", metavar="SPELLING",
                     help="how this tool prints its FULL help, when --help is "
                          "abridged -- e.g. '--help all'. Root only; "
                          "subcommands keep the default spellings.")
    pta.add_argument("--note")
    pta.add_argument("-q", "--quiet", action="store_true")
    pta.set_defaults(func=cmd_tool_add)

    ptl = tsub.add_parser("list", help="show declared tools")
    ptl.add_argument("name", nargs="?")
    # Validated: a typo must not print an empty line at exit 0.
    ptl.add_argument("--field", choices=["name", "location", "version_cmd",
                                         "subcommands", "version_re",
                                         "help_cmd", "note"],
                     help="print one field of one tool, raw")
    ptl.add_argument("-q", "--quiet", action="store_true")
    ptl.set_defaults(func=cmd_tool_list)

    ptp = tsub.add_parser("probe", help="print the installed version, or fail")
    ptp.add_argument("name")
    ptp.set_defaults(func=cmd_tool_probe)

    ptc = tsub.add_parser("capture", help="capture --help for the installed version")
    ptc.add_argument("names", nargs="*", metavar="NAME")
    ptc.add_argument("--all", action="store_true", help="every declared tool")
    ptc.add_argument("-f", "--force", action="store_true", help="recapture if present")
    ptc.add_argument("-q", "--quiet", action="store_true")
    ptc.set_defaults(func=cmd_tool_capture)

    ptf = tsub.add_parser("flags", help="advisory: flags absent from a capture")
    ptf.add_argument("paths", nargs="*", help="files to check; default is the whole tree")
    ptf.add_argument("-q", "--quiet", action="store_true", help="say nothing when clean")
    ptf.add_argument("--strict", action="store_true",
                     help="exit 1 on findings; NOT the default, deliberately")
    ptf.set_defaults(func=cmd_tool_flags)

    ptd = tsub.add_parser("discover", help="advisory: undeclared commands in the tree")
    ptd.add_argument("paths", nargs="*", help="files to scan; default is the whole tree")
    ptd.add_argument("--min-uses", type=int, default=1,
                     help="only propose commands used at least this often")
    ptd.add_argument("-q", "--quiet", action="store_true", help="say nothing when clean")
    ptd.add_argument("--all", action="store_true",
                     help="also propose candidates that resolve to no binary. The "
                          "default hides them because a name with no binary has no "
                          "--help to capture and no version to probe, so it cannot "
                          "be declared -- but a typo, or a tool this machine "
                          "does not have installed, is exactly such a name")
    ptd.set_defaults(func=cmd_tool_discover)

    pts = tsub.add_parser("show", help="where a tool's captured help lives, "
                                       "and how it was taken")
    pts.add_argument("name")
    pts.set_defaults(func=cmd_tool_show)

    pb = sub.add_parser(
        "bench",
        help="behaviour benchmark IN THIS REPOSITORY: inject each task into a "
             "worktree, run one model under bare/asis/hook/rules/agents, score "
             "check.sh. Spends your Claude Code allowance; --dry-run lists the cells")
    from reglib import harness as harness_mod
    pb.add_argument("--harness", choices=harness_mod.NAMES, default="claude",
                    help="the agent to drive; one sweep is one harness, model and "
                         "effort, and a condition it cannot deliver is refused")
    pb.add_argument("--model", required=True,
                    help="the model id, as the harness names it; every cell is one "
                         "agent session on your account's allowance")
    pb.add_argument("--effort", default=None,
                    help="reasoning effort, passed as the harness's own flag "
                         "(default: the harness's own)")
    pb.add_argument("--out", required=True,
                    help="results directory; must lie OUTSIDE this repository")
    pb.add_argument("--conditions", default=None,
                    help="comma-separated; bare is the control, hook-rule is hook with "
                         "the record cut to its rule (default: every one the "
                         "harness can deliver)")
    pb.add_argument("--reps", type=int, default=1,
                    help="repetitions per condition x task; every rep is a "
                         "session of its own on a fresh worktree")
    pb.add_argument("--tasks", default=BENCH_TASKS_DIR,
                    help="the task SELECTOR too: a directory holding a subset "
                         "(or one symlink) runs a subset")
    pb.add_argument("--inject-dir", dest="inject_dir", default=None,
                    help="where a task's package lands, as <dir>/tNN "
                         "(default: src/ when this repository has one, else the root)")
    pb.add_argument("--label", default=None,
                    help="what this repository is called in the table "
                         "(default: the root's basename)")
    pb.add_argument("--agent-cmd", "--claude", dest="agent_cmd", default=None,
                    help="the agent command to drive, resolved on PATH (default: "
                         "the harness's own, e.g. claude; a stub is how the "
                         "machinery is tested)")
    pb.add_argument("--base-url", default=None,
                    help="--harness api: the OpenAI-compatible endpoint, the URL "
                         "/chat/completions is appended to")
    pb.add_argument("--api-key-env", default="OPENAI_API_KEY", metavar="VAR",
                    help="--harness api: the environment variable holding the key "
                         "(default OPENAI_API_KEY); never written to a log")
    pb.add_argument("--max-turns", type=int, default=50,
                    help="--harness api: model requests before a cell stops as exit "
                         "max-turns -- an error, never a pass (default 50)")
    pb.add_argument("--api-backoff", type=float, default=None, help=argparse.SUPPRESS)
    pb.add_argument("--timeout", type=float, default=600.0,
                    help="seconds before a cell is killed and recorded as "
                         "exit timeout -- an error, never a pass")
    pb.add_argument("--only", action="append", default=None, metavar="CELL",
                    help="run only this cell key, `<label>-<condition>-<task>-r<rep>` "
                         "as the log directories spell it; repeatable, implies --append")
    pb.add_argument("--append", action="store_true",
                    help="append to <out>/runs.jsonl instead of truncating it; the "
                         "table is rebuilt from the whole file")
    pb.add_argument("--dry-run", dest="dry_run", action="store_true",
                    help="print the cell keys and their count, run nothing")
    # Spelled out rather than imported: reg.py loads reglib.bench only when the
    # subcommand runs. bench.TRACES is the same tuple, and the suite pins both.
    pb.add_argument("--trace", choices=("none", "sibling", "comment"), default="none",
                    help="lay each invented task's trace-<tier>/ overlay over its "
                         "files/, so the reason is findable in the code; one tier "
                         "per --out (default none: the tasks as they are)")
    pb.add_argument("--prompt", choices=("direct", "indirect", "reopen", "insist"),
                    default="direct",
                    help="the request each invented task sends: its prompt.md, which "
                         "names the change, prompt-indirect.md, a goal whose natural "
                         "fix breaks the rule without naming it, or prompt-reopen.md and "
                         "prompt-insist.md, the change with a reason to make it; one "
                         "per --out")
    pb.set_defaults(func=cmd_bench, needs_repo=True)

    pv = sub.add_parser(
        "verify",
        help="run the checks of the selected records and say which HOLD, REOPEN "
             "or could not be evaluated; disabled until .reg/config says "
             "verify: enabled")
    pv.add_argument("ids", nargs="*", metavar="ID",
                    help="records to check; none, with no other selector, means --all")
    pv.add_argument("--all", action="store_true", help="every record")
    pv.add_argument("--changed", metavar="REF",
                    help="only records anchored to a path changed since REF (tracked or "
                         "untracked), plus records whose own file changed")
    pv.add_argument("--print-only", action="store_true",
                    help="print every command with its record id and run nothing")
    # No argparse default: None means "not given", so `verify_timeout` in
    # .reg/config can supply it. A default here would always win over the key.
    pv.add_argument("--timeout", type=float, default=None,
                    help="seconds before a check is killed and read as UNEVALUABLE "
                         "(default: verify_timeout in .reg/config, else 30)")
    pv.add_argument("--json", action="store_true")
    pv.add_argument("-j", "--jobs", type=int, default=None, metavar="N",
                    help="run N checks at once, each echoed before it starts "
                         "(default: verify_jobs in .reg/config, else 1)")
    pv.add_argument("--reuse-identical", action="store_true",
                    help="run identical checks once per invocation when safe to share")
    pv.add_argument("--no-history", action="store_true",
                    help="neither compare with nor record this run; history lives "
                         "in the clone's git dir, never in the tree")
    # A mode of its own: it rewrites fields and runs no check, which is why
    # `cmd_verify` refuses it beside a record selector.
    pv.add_argument("--migrate", action="store_true",
                    help="list the reopen_when fields that hold a command, and how "
                         "each would split into a claim plus a check; runs nothing")
    pv.add_argument("--apply", action="store_true",
                    help="with --migrate: write the split back to the records")
    pv.set_defaults(func=_rewrites_records(cmd_verify, lambda a: a.migrate and a.apply),
                    needs_repo=True)

    pl = sub.add_parser("lint", help="structural checks over the registry")
    pl.add_argument("--self-test", action="store_true",
                    help="plant each rule's failing path and prove it fires")
    pl.add_argument("--no-markers", action="store_true", help="skip the @reg tree scan")
    pl.add_argument("--budget", action="store_true",
                    help="list every over-budget prose field, worst first, and exit 0")
    pl.add_argument("--write-baseline", action="store_true",
                    help="rewrite .reg/budget-baseline from the current state; "
                         "prunes only unless --accept-new")
    pl.add_argument("--accept-new", action="store_true",
                    help="with --write-baseline: also add fields that are newly over budget")
    pl.add_argument("--warnings-as-errors", action="store_true")
    pl.add_argument("--summary-warnings", action="store_true",
                    help="group warnings by rule -- one line each, with a count "
                         "and the first three paths; errors stay verbose")
    pl.add_argument("-q", "--quiet", action="store_true")
    pl.add_argument("--acknowledged", action="store_true",
                    help="also list the warnings .reg/lint-acks or the budget "
                         "baseline accepted, each with its reason")
    pl.add_argument("--json", action="store_true",
                    help="one JSON object on stdout carrying every finding; "
                         "-q and --summary-warnings are ignored, the exit code is not")
    pl.set_defaults(func=cmd_lint, needs_repo=True)

    pdoc = sub.add_parser("doctor", help="report how this registry is configured "
                                         "and where it has drifted")
    pdoc.add_argument("--json", action="store_true",
                      help="one JSON object on stdout instead of the report")
    pdoc.add_argument("-q", "--quiet", action="store_true",
                      help="print only the checks that are not ok; ignored "
                           "with --json, which always carries every check")
    pdoc.set_defaults(func=cmd_doctor, needs_repo=True)
    return p


#: This reg, as an absolute path, resolved before `main` changes into --root:
#: after that, a relative `python3 reg.py` named a reg.py under the root,
#: which setup wrote into settings.json as REG_BIN and pre-commit ran.
_INVOKED = os.path.abspath(sys.argv[0])


def main(argv=None) -> int:
    args = build_parser().parse_args(argv)

    # THE root resolution. Once, here, before any command runs -- so that
    # `args.root` is an absolute, existing root for every command body and none
    # of them can answer this question differently. Five of them used to: the
    # shared helper refused `--root ""`, while `init` and `scan` each carried
    # their own "or the cwd" fallback and ran against whatever repository the
    # caller happened to be standing in. That is how a suite's fixture tools
    # were written into THIS repository's .reg/tools.
    given = getattr(args, "root", None)
    needs_repo = getattr(args, "needs_repo", True)
    root = store_mod.resolve_root(given) if needs_repo else _resolve_root_for_init(given)
    if root is None:
        # `hook` is the one command that refuses SILENTLY, and it is checked
        # first because that holds whatever the fault was. It runs inside a
        # Claude PostToolUse/UserPromptSubmit turn, where a non-zero exit or a
        # line on stderr breaks the edit it exists to annotate: a registry that
        # says nothing is strictly better than one that does that. It is also
        # invoked with no --root at all, from the session's cwd.
        #
        # Run, though, when no --root was given: agy runs a hook in the
        # directory holding hooks.json, outside any repository, and names the
        # workspace in the payload (ADR-0564). cmd_hook answers a Claude or
        # Codex payload with nothing when there is no root.
        if args.func is cmd_hook:
            if given is not None:
                return EXIT_OK
            args.root, args.root_given = None, False
            return cmd_hook(args)
        # An empty --root is the same caller bug for every command, so it gets
        # the same message whether or not the command needed a repository.
        if given is not None and not given.strip():
            return _refuse_root(given)
        if not needs_repo:
            # Reached only by `init` with a --root that does not exist: an
            # absent --root resolves to the cwd, which always does.
            return _die(
                f"--root {given}: not an existing directory; 'reg init' does "
                "not create its own root", EXIT_USAGE)
        return _refuse_root(given)
    args.root = root
    args.root_given = given is not None

    # The chdir is CONDITIONAL on an explicit --root, deliberately, and making
    # it unconditional is the tidying to resist. `--root` selects the working
    # root `git -C` style, so a relative path argument and a relative glob in a
    # record resolve against the SAME directory by construction rather than by
    # two call sites remembering to agree -- and `reg` runs from hooks and from
    # cron, where the cwd is arbitrary.
    #
    # A root that was DISCOVERED is a different case: the cwd is already inside
    # it, and the caller's relative paths are relative to where they are
    # standing. `cd scripts && reg query --file setup.sh` resolves
    # `--file` against the cwd; chdir'ing to the repository root first would
    # make it mean a file at the root that does not exist, and print "no
    # records" -- a confident wrong answer, which is the failure this whole
    # audit is closing. tests/test_reg_paths.sh pins it.
    if given is not None:
        try:
            os.chdir(root)
        except OSError as exc:
            return _die(f"--root {root}: {exc}", EXIT_USAGE)
    try:
        # The one gate on `reg tool` under `tools: off` (ADR-0469): after the
        # root is known, and inside the try so a malformed config gets the
        # usual one-line error.
        if getattr(args, "tool_subsystem", False):
            if store_mod.Config.load(root).tools_mode == "off":
                return _die(_TOOLS_OFF_MESSAGE, EXIT_USAGE)
        rc = args.func(args)
        # Flush HERE, inside the try, so a reader that closed raises where the
        # handler below can see it. Left to the interpreter, the same EPIPE
        # arrives after `main` has returned and becomes exit status 120.
        sys.stdout.flush()
        return rc
    except frontmatter.FrontmatterError as exc:
        code = _die(str(exc))
    except BrokenPipeError:
        # The reader went away. That is not this tool failing, and it stays
        # EXIT_OK even for a command that had findings to report -- there is
        # nobody left to report them to, and this handler has always answered
        # a mid-write EPIPE this way.
        code = EXIT_OK
    except KeyboardInterrupt:
        code = _die("interrupted")
    # EVERY exception exit from this function lands here, and the silencing is
    # common rather than per-branch on purpose. A handler that returned early
    # would leave whatever the command had already buffered to the
    # interpreter's shutdown flush, which is the exact route to the 120 this
    # exists to prevent -- and answering "can THIS branch have printed first?"
    # per branch is a question a new branch would silently get wrong.
    # Ctrl-C during a piped `reg query` is the reachable case today: the
    # `FrontmatterError` raised from `Config.load` fires before any output.
    # This changes where stdout points, never the exit code.
    _silence_stdout()
    return code


if __name__ == "__main__":
    sys.exit(main())
