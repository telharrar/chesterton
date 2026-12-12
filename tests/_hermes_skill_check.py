"""What an installed Hermes Agent says about each shipped skill (ADR-0530).

    <hermes's python> -I _hermes_skill_check.py <engine dir> <skills dir>

Run by tests/test_reg_skills_portable.sh with the interpreter and engine that
`hermes --print-runtime-command` names. It calls only Hermes's read-only
checks -- the frontmatter validator a hub install applies and the security
scanner whose `dangerous` verdict blocks an install even with --force -- and
prints one JSON object per skill.
"""
import json
import pathlib
import sys

engine, skills = sys.argv[1], pathlib.Path(sys.argv[2])
sys.path.insert(0, engine)
import hermes_bootstrap  # noqa: E402,F401 -- puts Hermes's own dependencies on sys.path
from tools import skills_guard  # noqa: E402
from tools.skill_manager_tool import _validate_frontmatter  # noqa: E402
from tools.skills_hub_models import _referenced_support_paths  # noqa: E402

out = {}
for skill_md in sorted(skills.glob("*/SKILL.md")):
    text = skill_md.read_text(encoding="utf-8")
    result = skills_guard.scan_skill(skill_md.parent, source="telharrar/chesterton")
    allowed, why = skills_guard.should_allow_install(result)
    out[skill_md.parent.name] = {
        "frontmatter": _validate_frontmatter(text) or "ok",
        # None means Hermes refuses the bundle as a path-traversal attempt.
        "referenced": sorted(_referenced_support_paths(text) or []) if
        _referenced_support_paths(text) is not None else None,
        "verdict": result.verdict,
        "allowed": allowed,
        "why": why,
        "serious": [f"{f.severity} {f.file}:{f.line} {f.description}"
                    for f in result.findings if f.severity in ("critical", "high")],
    }
print(json.dumps(out, indent=2))
