"""Check the shipped instructions against the CLI without evaluating Markdown as shell."""
import json
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from reglib.record import KINDS

skills = ROOT / "skills"
decision = (skills / "decision-registry/SKILL.md").read_text()
curation = (skills / "reg-curate-docs/SKILL.md").read_text()
contracts = (skills / "reg-curate-docs/file-contracts.md").read_text()


def example(prefix):
    block, = re.findall(r"^(" + re.escape(prefix) + r".*?)\n```", decision, re.M | re.S)
    # The sample uses Bash ANSI quoting for its optional dated body.
    args = shlex.split(block.replace("\\\n", "").replace("$'##", "'##"))[1:]
    if "--append-body" in args:
        index = args.index("--append-body") + 1
        args[index] = args[index].replace("\\n", "\n")
    return args


for kind in KINDS.values():
    rows = [line for line in contracts.splitlines()
            if line.startswith("| ") and kind.name in line.split("|")[1].lower()]
    row, = rows
    for state, cell in zip(("open", "closed"), row.split("|")[2:4]):
        assert set(re.findall(r"`([\w-]+)`", cell)) == {
            d.name for d in kind.dispositions if d.state == state
        }, (kind.name, state, cell)

assert "bash -c" not in curation
assert "reg verify --print-only" in curation
assert curation.count("reg verify --all") == 1
assert "reg verify --changed HEAD" in curation
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)

    def cli(*args):
        return subprocess.check_output([sys.executable, "-B", str(ROOT / "reg.py"), *args],
                                       cwd=root, text=True)

    cli("init")
    for path in ("src/io/read.py", "tests/test_cache.sh"):
        (root/path).parent.mkdir(parents=True)
        (root/path).touch()
    cli(*example("reg new --kind fallback --title \"Retry"))
    cli("new", "--kind", "deferred", "--title", "Prune cache", "--affects",
        "src/io/read.py", "--disposition", "open")
    close = example("reg set TODO-0042")
    close[1] = "TODO-0002"
    cli(*close)
    risk, task = json.loads(cli("query", "--json"))
    assert risk["reopen_when"] and not risk["check"]
    assert task["disposition"] == "done" and task["reopen_when"]
    assert task["check"] and not task["check"].startswith("!")
    assert task["check"] in cli("verify", "--print-only")
    cli("lint", "--warnings-as-errors")

    # Exercise the positive control with a known command. Never run an
    # arbitrary check extracted from a Markdown example.
    cli("set", task["id"], "--check", "true")
    with (root/".reg/config").open("a") as config:
        config.write("\nverify: enabled\n")
    result = subprocess.run([sys.executable, "-B", str(ROOT / "reg.py"), "verify",
                             "--all", "--reuse-identical", "--no-history", "--json"],
                            cwd=root, capture_output=True, text=True)
    assert result.returncode == 5, result
    assert {r["id"]: r["outcome"] for r in json.loads(result.stdout)} == {
        risk["id"]: "NO-CHECK", task["id"]: "REOPEN"
    }
