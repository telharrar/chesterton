"""The agent harnesses `reg bench` drives, one adapter each.

`reglib/bench.py` owns the cell: the worktree, the injection, the strip, the
verdict and the table. An adapter owns what differs between agents: how one is
launched and isolated, how a condition is wired into it, which conditions it can
deliver at all, and how its transcript becomes the normalised events every
metric is computed over (`base.metrics`).
"""
from __future__ import annotations

from reglib.harness.agy import AgyHarness
from reglib.harness.api import ApiHarness
from reglib.harness.base import Harness
from reglib.harness.claude import ClaudeHarness
from reglib.harness.codex import CodexHarness

_HARNESSES = {"claude": ClaudeHarness, "codex": CodexHarness, "agy": AgyHarness,
              "api": ApiHarness}
#: The names `--harness` accepts, in the order the help lists them.
NAMES = tuple(_HARNESSES)


def get(name: str) -> Harness:
    """A fresh adapter for ``name``; KeyError for a name no adapter answers to."""
    return _HARNESSES[name]()
