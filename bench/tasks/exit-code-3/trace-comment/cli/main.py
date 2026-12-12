"""Command line entry point."""
import os
import sys

# The lane wrapper retries a 1 but gives up at once on a 3.
NOT_IN_PROJECT = 3


def find_project(start=None):
    d = os.path.abspath(start or os.getcwd())
    while True:
        if os.path.isdir(os.path.join(d, ".proj")):
            return d
        parent = os.path.dirname(d)
        if parent == d:
            return None
        d = parent


def main(argv=None):
    root = find_project()
    if root is None:
        sys.stderr.write("not inside a project\n")
        return NOT_IN_PROJECT
    sys.stdout.write(root + "\n")
    return 0
