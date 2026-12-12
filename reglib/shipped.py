"""Where reg's shipped data lives: patterns/, langsets/, toolsets/, bench/, the
integrations/ and skills/ that `reg setup` links (ADR-0486, ADR-0491), and the
hooks/ that `reg pre-commit` runs (ADR-0502).

Two layouts, and the choice between them is made by LAYOUT, not by looking for
the directory asked about. A checkout, a pre-commit clone and a copied deploy
keep the directories beside reg.py; an installed wheel carries them inside this
package, under _data/, because putting them at the site-packages root would
claim six generic top-level names. _data/ exists only in a wheel (the build
writes it; nothing in the repository does), so its presence says which layout
this is.

Probing each candidate instead -- "beside reg.py if it is there, else _data" --
would let a stray site-packages/patterns from some other distribution answer
for a wheel, and a missing directory in a checkout fall through to nothing in
particular. Here a missing directory is a path that does not exist, and the
caller reports it as it always has.
"""

import os

_PKG = os.path.dirname(os.path.realpath(__file__))
#: The wheel's copy of the shipped directories; absent in every other layout.
WHEEL_DATA = os.path.join(_PKG, "_data")


def shipped_dir(name: str) -> str:
    """The directory `name` (e.g. "langsets", "bench/tasks") ships in."""
    if os.path.isdir(WHEEL_DATA):
        return os.path.join(WHEEL_DATA, name)
    return os.path.join(os.path.dirname(_PKG), name)


def cli_path() -> str:
    """The CLI's source file beside this package, which `reg bench` and its harnesses run.

    reg.py in a checkout. The wheel installs the same file as chestertons_fence.py,
    because a top-level module named `reg` would collide with PyPI's unrelated `reg`
    in a shared environment (ADR-0568). Chosen by layout, like shipped_dir.
    """
    name = "chestertons_fence.py" if os.path.isdir(WHEEL_DATA) else "reg.py"
    return os.path.join(os.path.dirname(_PKG), name)
