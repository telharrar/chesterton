"""`reg setup claude`: the Claude Code hook and the skills, from what reg ships.
`reg setup skills DIR...`: the skills alone, into any agent's skills directory
(ADR-0501), by the same rules.
`reg setup codex`: the same hook for Codex (ADR-0504) -- the script linked
under `$CODEX_HOME` (default `~/.codex`) and its two entries merged into
hooks.json, whose shape is settings.json's. No skills: Codex reads them from
`~/.agents/skills`, which `reg setup skills` covers.
`reg setup agy`: the same script for Antigravity CLI (ADR-0564) -- linked
under `~/.gemini/config`, and a hook named "reg" added to the hooks.json there,
whose top-level keys are hook names. PreInvocation entries are flat handlers;
PostToolUse entries are matcher groups. Skills, again, through `reg setup
skills ~/.agents/skills`.
`reg setup hermes`: the Hermes Agent plugin reg ships (ADR-0565), linked as
`$HERMES_HOME/plugins/chesterton` (default `~/.hermes`). Nothing else is
written: Hermes loads a plugin only once it is enabled, and enabling it --
`hermes plugins enable chesterton` -- is the person's consent step, not reg's.
`reg setup minimax`: the same hook for MiniMax Code (ADR-0567) -- the script
linked under its data dir (`$MINIMAX_DATA_DIR`, default `~/.minimax`) and the
two entries merged into the hooks.json there, which has settings.json's shape
plus a top-level "enabled": the file's hooks run only when it is true. reg
sets it only where nothing else would start running (_plan_settings).
`reg setup pi`: the pi extension reg ships (ADR-0566), linked as
`extensions/chesterton` under pi's agent dir (`$PI_CODING_AGENT_DIR`, default
`~/.pi/agent`), where pi loads every extension it finds. Skills through `reg
setup skills ~/.agents/skills`, which pi reads.

Three things, under Claude's config directory (`$CLAUDE_CONFIG_DIR`, default
`~/.claude`, the same one `reg doctor` reads):

  reg-hook.sh                    -> a LINK to the shipped integrations/claude/reg-hook.sh
  skills/decision-registry       -> a LINK to the shipped skills/decision-registry
  skills/reg-curate-docs         -> a LINK to the shipped skills/reg-curate-docs
  settings.json                  -> PostToolUse and UserPromptSubmit entries running
                                    `env REG_BIN='<this reg>' bash '<reg-hook.sh>'`

and, with `--mod` (ADR-0516), a fourth: the Claude Code mod that shows a hover
card for every record ID a reply names, and a pane of the open records
(`/registry`, ADR-0593).

  reg-hover                      -> a LINK to the shipped integrations/claude/reg-hover
  settings.json                  -> that link appended to env.CLAUDE_CODE_PLUGIN_DIRS

The mod is opt-in, and once there it stays: a later run without `--mod` keeps
its link current and its entry in place, so the run that follows every upgrade
(which knows nothing of the flag) re-points it into the new install. It is there
while both halves are; removing either by hand turns it off, and a run drops an
entry whose link is gone rather than leave Claude Code a folder that is not.

Links, not copies (ADR-0491): a link follows every upgrade of the install it
points into, and "is this a link to a reg tree" is a question a script can
answer, so reg knows what it may replace. A copy would go stale on the next
upgrade and could not be told apart from a hand-edited file.

Everything is PLANNED before anything is written. A path reg did not make -- a
real file or directory, a link into something that is not a reg tree, a hook
command written by hand -- is a conflict; with any conflict and no `--force`
the run reports them all and writes nothing, because a half-applied setup is
worse than either outcome. `--force` moves a real file or directory aside
(never deletes it) and rewrites a hand-written command in place. A
settings.json that does not parse is refused even with `--force`: rewriting it
would discard whatever it held.
"""

from __future__ import annotations

import datetime
import json
import os
import re

from . import atomic
from . import shipped

#: Shipped path -> where it goes under the config directory.
LINKS = (
    (os.path.join("integrations", "claude", "reg-hook.sh"), "reg-hook.sh"),
    (os.path.join("skills", "decision-registry"), os.path.join("skills", "decision-registry")),
    (os.path.join("skills", "reg-curate-docs"), os.path.join("skills", "reg-curate-docs")),
)
#: The mod: (shipped path, where it goes under the config directory).
MOD = (os.path.join("integrations", "claude", "reg-hover"), "reg-hover")
#: Where Claude Code reads extra plugin folders from, in settings.json's env.
PLUGIN_DIRS = "CLAUDE_CODE_PLUGIN_DIRS"
#: The skill rows of LINKS, as (shipped path, name inside a skills directory).
SKILLS = tuple((rel, os.path.basename(rel)) for rel, _ in LINKS
               if rel.startswith("skills" + os.sep))
HOOK_DEST = "reg-hook.sh"
#: (event, matcher). UserPromptSubmit takes no matcher; one there is ignored, not applied.
EVENTS = (("PostToolUse", "Edit|Write|NotebookEdit"), ("UserPromptSubmit", None))
#: Codex edits files with one tool, apply_patch, and its matcher is a regex.
CODEX_EVENTS = (("PostToolUse", "^apply_patch$"), ("UserPromptSubmit", None))
#: MiniMax Code's file-writing tools, as its own hooks name them.
MINIMAX_EVENTS = (("PostToolUse", "edit|write"), ("UserPromptSubmit", None))
#: The Codex rows: the hook script alone.
CODEX_LINKS = tuple(row for row in LINKS if row[1] == HOOK_DEST)
#: The name of reg's entry among agy's named hooks.
AGY_HOOK_NAME = "reg"
#: The pi extension: (shipped path, where it goes under pi's agent dir).
PI_EXTENSION = (os.path.join("integrations", "pi", "chesterton"),
                os.path.join("extensions", "chesterton"))
#: The Hermes plugin: (shipped path, where it goes under Hermes's home).
HERMES_PLUGIN = (os.path.join("integrations", "hermes", "chesterton"),
                 os.path.join("plugins", "chesterton"))
#: Seconds. The hook returns in a fifth of a second; the headroom is for a
#: stalled network filesystem, where a killed hook silently delivers nothing.
TIMEOUT = 30


def config_dir() -> str:
    return os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")


def codex_config_dir() -> str:
    return os.environ.get("CODEX_HOME") or os.path.expanduser("~/.codex")


def hermes_home() -> str:
    """Hermes's home, as Hermes resolves it: HERMES_HOME, else ~/.hermes."""
    return os.environ.get("HERMES_HOME") or os.path.expanduser(os.path.join("~", ".hermes"))


def minimax_data_dir() -> str:
    """MiniMax Code's data dir: MINIMAX_DATA_DIR, else ~/.minimax."""
    return (os.environ.get("MINIMAX_DATA_DIR")
            or os.path.expanduser(os.path.join("~", ".minimax")))


def pi_agent_dir() -> str:
    """pi's agent dir, as pi resolves it: PI_CODING_AGENT_DIR, else ~/.pi/agent."""
    return (os.environ.get("PI_CODING_AGENT_DIR")
            or os.path.expanduser(os.path.join("~", ".pi", "agent")))


def agy_config_dir() -> str:
    """agy reads its user hooks.json here; it has no variable that moves it."""
    return os.path.expanduser(os.path.join("~", ".gemini", "config"))


def hook_command(reg_path: str, hook_path: str) -> str:
    """The settings entry's command. REG_BIN carries the CLI, so the hook never
    guesses where reg is (reg-hook.sh's header)."""
    return f"env REG_BIN='{reg_path}' bash '{hook_path}'"


_HOOK_COMMAND_RE = re.compile(r"env REG_BIN='([^']*)' bash '([^']*)'")


def _runs_same_files(cmd: str, want: str) -> bool:
    """Whether a command of hook_command's shape runs the reg and the script
    `want` runs, by another path: one install is reached through more than one
    link (a symlinks directory, the tool's own bin), and either may be the one
    that wrote the entry."""
    have, need = _HOOK_COMMAND_RE.fullmatch(cmd), _HOOK_COMMAND_RE.fullmatch(want)
    if have is None or need is None:
        return False
    return all(os.path.realpath(a) == os.path.realpath(b)
               for a, b in zip(have.groups(), need.groups()))


class Plan:
    def __init__(self):
        self.steps = []       # (verb, path, detail) -- what will be (or was) done
        self.conflicts = []   # (path, why) -- refused without --force
        self.fatal = []       # (path, why) -- refused even with --force
        self._apply = []      # callables, run in order once the plan is accepted

    def add(self, verb, path, detail, apply=None):
        self.steps.append((verb, path, detail))
        if apply is not None:
            self._apply.append(apply)

    def changes(self) -> int:
        """Paths changed: settings.json wired and listed in one run is one write."""
        return len({path for verb, path, _ in self.steps if verb != "unchanged"})

    def apply(self):
        for fn in self._apply:
            fn()


def _is_reg_link(current: str, rel: str) -> bool:
    """A link reg made: its target ends in the shipped path it was made for, in
    a checkout (<clone>/skills/x) or an installed wheel (.../_data/skills/x)."""
    return os.path.normpath(current).endswith(os.sep + rel)


def _aside(path: str) -> str:
    stamp = datetime.datetime.now().strftime("%Y%m%d%H%M%S")
    return f"{path}.reg-replaced-{stamp}"


def _plan_link(plan: Plan, rel: str, dest: str, force: bool) -> None:
    target = shipped.shipped_dir(rel)

    def make_link():
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        tmp = f"{dest}.reg-tmp-{os.getpid()}"
        os.symlink(target, tmp)
        os.replace(tmp, dest)    # atomic over an existing link

    if os.path.islink(dest):
        current = os.readlink(dest)
        if current == target:
            plan.add("unchanged", dest, f"-> {target}")
        elif _is_reg_link(current, rel) or force:
            plan.add("relinked", dest, f"-> {target} (was -> {current})", make_link)
        else:
            plan.conflicts.append((dest, f"a link to {current}, which is not reg's"))
    elif os.path.lexists(dest):
        if force:
            aside = _aside(dest)
            plan.add("replaced", dest, f"-> {target} (yours moved to {aside})",
                     lambda: (os.rename(dest, aside), make_link()))
        else:
            plan.conflicts.append((dest, "a real file or directory, not a link reg made"))
    else:
        plan.add("linked", dest, f"-> {target}", make_link)


def _hook_commands(hooks) -> list:
    """Every command string in a settings-shaped "hooks" object."""
    return [h.get("command") for groups in (hooks.values() if isinstance(hooks, dict) else ())
            if isinstance(groups, list) for g in groups if isinstance(g, dict)
            for h in (g.get("hooks") or []) if isinstance(h, dict)
            and isinstance(h.get("command"), str)]


def _plan_settings(plan: Plan, path: str, want: str, force: bool, events=EVENTS,
                   plugin_dir: str | None = None, unlist_dir: str | None = None,
                   scope_switch: bool = False) -> None:
    if os.path.exists(path):
        try:
            with open(path, encoding="utf-8") as fh:
                data = json.load(fh)
        except (OSError, ValueError) as exc:
            plan.fatal.append((path, f"cannot be read as JSON ({exc}); fix it by hand"))
            return
        if not isinstance(data, dict):
            plan.fatal.append((path, "is not a JSON object; fix it by hand"))
            return
    else:
        data = {}
    before = json.dumps(data, sort_keys=True)
    # MiniMax Code's top-level "enabled" (scope_switch): absent means off. Set
    # only when no hook but reg's is in the file, so nothing that never ran
    # starts running; any other case is the person's to decide.
    others = [c for c in _hook_commands(data.get("hooks")) if "reg-hook" not in c]

    hooks = data.setdefault("hooks", {})
    if not isinstance(hooks, dict):
        plan.fatal.append((path, '"hooks" is not an object; fix it by hand'))
        return
    for event, matcher in events:
        groups = hooks.setdefault(event, [])
        if not isinstance(groups, list):
            plan.fatal.append((path, f'"hooks.{event}" is not a list; fix it by hand'))
            return
        found = False
        for group in groups:
            for hook in (group.get("hooks") or []) if isinstance(group, dict) else []:
                cmd = hook.get("command") if isinstance(hook, dict) else None
                if not isinstance(cmd, str) or "reg-hook" not in cmd:
                    continue
                found = True
                if cmd == want or _runs_same_files(cmd, want):
                    continue
                if force:
                    hook["command"] = want
                else:
                    plan.conflicts.append(
                        (path, f"{event} already runs a reg hook as written by hand: {cmd}"))
        if not found:
            group = {"matcher": matcher} if matcher else {}
            group["hooks"] = [{"type": "command", "command": want, "timeout": TIMEOUT}]
            groups.append(group)

    if scope_switch and "enabled" not in data and not others:
        data["enabled"] = True

    hooks_after = json.dumps(data, sort_keys=True)

    if plugin_dir is not None:
        env = data.setdefault("env", {})
        if not isinstance(env, dict):
            plan.fatal.append((path, '"env" is not an object; fix it by hand'))
            return
        listed = env.get(PLUGIN_DIRS, "")
        if not isinstance(listed, str):
            plan.fatal.append((path, f'"env.{PLUGIN_DIRS}" is not a string; fix it by hand'))
            return
        # Every other folder stays, in its place: this value outranks one
        # exported in the shell, so it may be the person's only list.
        dirs = [d for d in listed.split(os.pathsep) if d]
        if plugin_dir not in dirs:
            env[PLUGIN_DIRS] = os.pathsep.join(dirs + [plugin_dir])
    elif unlist_dir is not None:
        # The mod's link is gone: its entry would point Claude Code at nothing.
        env = data.get("env")
        listed = env.get(PLUGIN_DIRS) if isinstance(env, dict) else None
        dirs = listed.split(os.pathsep) if isinstance(listed, str) else []
        if unlist_dir in dirs:
            env[PLUGIN_DIRS] = os.pathsep.join(d for d in dirs if d != unlist_dir)
            if not env[PLUGIN_DIRS]:
                del env[PLUGIN_DIRS]

    if json.dumps(data, sort_keys=True) == before:
        held = "both hook entries in place"
        plan.add("unchanged", path, held + (" and the mod listed" if plugin_dir else ""))
        return
    text = json.dumps(data, indent=2) + "\n"

    def write():
        os.makedirs(os.path.dirname(path), exist_ok=True)
        atomic.atomic_write_text(path, text)

    if hooks_after != before:
        plan.add("wired", path, f"PostToolUse and UserPromptSubmit run: {want}", write)
        write = None
    if json.dumps(data, sort_keys=True) != hooks_after:
        if plugin_dir is not None:
            plan.add("listed", path, f"{PLUGIN_DIRS} loads {plugin_dir}", write)
        else:
            plan.add("unlisted", path, f"{PLUGIN_DIRS} no longer loads {unlist_dir}, "
                                       "whose link is gone", write)


def _check_shipped(plan: Plan, rows) -> None:
    for rel, _ in rows:
        src = shipped.shipped_dir(rel)
        if not os.path.exists(src):
            plan.fatal.append((src, "is not shipped with this reg; the install is incomplete"))


def plan_skills(dirs, force: bool) -> Plan:
    """Everything `reg setup skills` would do, for every DIR, decided before any
    of it is done: one conflict in one DIR writes nothing anywhere (ADR-0501)."""
    plan = Plan()
    _check_shipped(plan, SKILLS)
    for d in dirs:
        if os.path.lexists(d) and not os.path.isdir(d):
            plan.fatal.append((d, "is not a directory"))
    if plan.fatal:
        return plan
    for d in dirs:
        for rel, name in SKILLS:
            _plan_link(plan, rel, os.path.join(d, name), force)
    return plan


def _listed_plugin_dirs(settings: str) -> list[str]:
    """The folders settings.json's env.CLAUDE_CODE_PLUGIN_DIRS lists; none when
    it cannot be read (_plan_settings reports why)."""
    try:
        with open(settings, encoding="utf-8") as fh:
            listed = json.load(fh).get("env", {}).get(PLUGIN_DIRS)
    except (OSError, ValueError, AttributeError):
        return []
    return listed.split(os.pathsep) if isinstance(listed, str) else []


def mod_is_set_up(cfg: str) -> bool:
    """The mod's link is reg's and settings.json lists it: a run without --mod
    keeps it. Removing either turns the mod off, and no later run brings it back."""
    dest = os.path.join(cfg, MOD[1])
    return (os.path.islink(dest) and _is_reg_link(os.readlink(dest), MOD[0])
            and dest in _listed_plugin_dirs(os.path.join(cfg, "settings.json")))


def plan_claude(reg_path: str, cfg: str, force: bool, mod: bool = False) -> Plan:
    """Everything `reg setup claude` would do, decided before any of it is done.
    With `mod`, or once the mod is set up, the mod too (ADR-0516)."""
    plan = Plan()
    mod = mod or mod_is_set_up(cfg)
    _check_shipped(plan, LINKS + ((MOD,) if mod else ()))
    if "'" in reg_path or "'" in cfg:
        plan.fatal.append((reg_path, "a path holding a single quote cannot be written "
                                     "into the hook command"))
    if plan.fatal:
        return plan
    for rel, dest in LINKS + ((MOD,) if mod else ()):
        _plan_link(plan, rel, os.path.join(cfg, dest), force)
    want = hook_command(reg_path, os.path.join(cfg, HOOK_DEST))
    dest = os.path.join(cfg, MOD[1])
    _plan_settings(plan, os.path.join(cfg, "settings.json"), want, force,
                   plugin_dir=dest if mod else None,
                   unlist_dir=None if mod or os.path.lexists(dest) else dest)
    return plan


def plan_codex(reg_path: str, cfg: str, force: bool) -> Plan:
    """Everything `reg setup codex` would do, decided before any of it is done:
    the hook script linked under Codex's config dir, and its entries in hooks.json
    (ADR-0504). The same script as Claude's: it hands the payload to `reg hook`,
    which reads Codex's apply_patch as well as Claude's edits."""
    plan = Plan()
    _check_shipped(plan, CODEX_LINKS)
    if "'" in reg_path or "'" in cfg:
        plan.fatal.append((reg_path, "a path holding a single quote cannot be written "
                                     "into the hook command"))
    if plan.fatal:
        return plan
    for rel, dest in CODEX_LINKS:
        _plan_link(plan, rel, os.path.join(cfg, dest), force)
    want = hook_command(reg_path, os.path.join(cfg, HOOK_DEST))
    _plan_settings(plan, os.path.join(cfg, "hooks.json"), want, force, CODEX_EVENTS)
    return plan


def _plan_agy_hooks(plan: Plan, path: str, want: str, force: bool) -> None:
    """reg's two entries in agy's hooks.json, by _plan_settings' rules: an entry
    running a reg hook under ANY hook name counts, so a hand-made one is never
    doubled; one written by hand differently is a conflict; `"enabled": false`
    on reg's hook is the person's choice and stays."""
    from . import hook_agy
    if os.path.exists(path):
        try:
            with open(path, encoding="utf-8") as fh:
                data = json.load(fh)
        except (OSError, ValueError) as exc:
            plan.fatal.append((path, f"cannot be read as JSON ({exc}); fix it by hand"))
            return
        if not isinstance(data, dict):
            plan.fatal.append((path, "is not a JSON object; fix it by hand"))
            return
    else:
        data = {}
    before = json.dumps(data, sort_keys=True)
    ours = data.get(AGY_HOOK_NAME)
    if ours is not None and not isinstance(ours, dict):
        plan.fatal.append((path, f'"{AGY_HOOK_NAME}" is not an object; fix it by hand'))
        return
    for event in ("PreInvocation", "PostToolUse"):
        found = False
        for name, spec in data.items():
            entries = spec.get(event) if isinstance(spec, dict) else None
            if not isinstance(entries, list):
                continue
            handlers = (entries if event == "PreInvocation" else
                        [h for g in entries if isinstance(g, dict)
                         for h in (g.get("hooks") or [])])
            for hook in handlers:
                cmd = hook.get("command") if isinstance(hook, dict) else None
                if not isinstance(cmd, str) or "reg-hook" not in cmd:
                    continue
                found = True
                if cmd == want or _runs_same_files(cmd, want):
                    continue
                if force:
                    hook["command"] = want
                else:
                    plan.conflicts.append(
                        (path, f"{event} already runs a reg hook as written by hand "
                               f"(hook \"{name}\"): {cmd}"))
        if found:
            continue
        spec = data.setdefault(AGY_HOOK_NAME, {})
        entries = spec.setdefault(event, [])
        if not isinstance(entries, list):
            plan.fatal.append((path, f'"{AGY_HOOK_NAME}.{event}" is not a list; fix it by hand'))
            return
        handler = {"type": "command", "command": want, "timeout": TIMEOUT}
        entries.append(handler if event == "PreInvocation"
                       else {"matcher": hook_agy.MATCHER, "hooks": [handler]})
    if json.dumps(data, sort_keys=True) == before:
        plan.add("unchanged", path, "both hook entries in place")
        return
    text = json.dumps(data, indent=2) + "\n"

    def write():
        os.makedirs(os.path.dirname(path), exist_ok=True)
        atomic.atomic_write_text(path, text)

    plan.add("wired", path, f"PreInvocation and PostToolUse run: {want}", write)


def plan_agy(reg_path: str, cfg: str, force: bool) -> Plan:
    """Everything `reg setup agy` would do, decided before any of it is done:
    the hook script linked under agy's config dir, and reg's named hook in its
    hooks.json (ADR-0564). The same script as Claude's: `reg hook` tells agy's
    payloads apart and answers in agy's shape."""
    plan = Plan()
    _check_shipped(plan, CODEX_LINKS)
    if "'" in reg_path or "'" in cfg:
        plan.fatal.append((reg_path, "a path holding a single quote cannot be written "
                                     "into the hook command"))
    if plan.fatal:
        return plan
    for rel, dest in CODEX_LINKS:
        _plan_link(plan, rel, os.path.join(cfg, dest), force)
    want = hook_command(reg_path, os.path.join(cfg, HOOK_DEST))
    _plan_agy_hooks(plan, os.path.join(cfg, "hooks.json"), want, force)
    return plan


def plan_hermes(home: str, force: bool) -> Plan:
    """Everything `reg setup hermes` would do: the plugin linked under Hermes's
    home (ADR-0565). The plugin finds the reg to run from the install it is
    linked into, so the link alone carries it."""
    plan = Plan()
    _check_shipped(plan, (HERMES_PLUGIN,))
    if plan.fatal:
        return plan
    _plan_link(plan, HERMES_PLUGIN[0], os.path.join(home, HERMES_PLUGIN[1]), force)
    return plan


def plan_pi(agent_dir: str, force: bool) -> Plan:
    """Everything `reg setup pi` would do: the extension linked under pi's agent
    dir (ADR-0566). Like the Hermes plugin, it finds its reg from the install
    it is linked into."""
    plan = Plan()
    _check_shipped(plan, (PI_EXTENSION,))
    if plan.fatal:
        return plan
    _plan_link(plan, PI_EXTENSION[0], os.path.join(agent_dir, PI_EXTENSION[1]), force)
    return plan


def plan_minimax(reg_path: str, data_dir: str, force: bool) -> Plan:
    """Everything `reg setup minimax` would do: the hook script linked under
    MiniMax Code's data dir and its two entries in hooks.json (ADR-0567). The
    same script as Claude's: MiniMax sends Claude's payload fields."""
    plan = Plan()
    _check_shipped(plan, CODEX_LINKS)
    if "'" in reg_path or "'" in data_dir:
        plan.fatal.append((reg_path, "a path holding a single quote cannot be written "
                                     "into the hook command"))
    if plan.fatal:
        return plan
    for rel, dest in CODEX_LINKS:
        _plan_link(plan, rel, os.path.join(data_dir, dest), force)
    want = hook_command(reg_path, os.path.join(data_dir, HOOK_DEST))
    _plan_settings(plan, os.path.join(data_dir, "hooks.json"), want, force, MINIMAX_EVENTS,
                   scope_switch=True)
    return plan


def minimax_switch_note(data_dir: str) -> str:
    """What to tell the person when MiniMax Code will not run the file's hooks."""
    path = os.path.join(data_dir, "hooks.json")
    try:
        with open(path, encoding="utf-8") as fh:
            enabled = json.load(fh).get("enabled")
    except (OSError, ValueError, AttributeError):
        return ""  # nothing written to read back; setup reported why  @reg 0567
    if enabled is True:
        return ""
    if enabled is False:
        return (f'{path} says "enabled": false, so MiniMax Code runs none of them, reg\'s '
                'included. Set it to true when you want them to run.')
    return (f'MiniMax Code runs the hooks in {path} only when it says "enabled": true. reg did '
            'not set it, because other hooks there have never run. Add "enabled": true when '
            'you want all of them to run.')
