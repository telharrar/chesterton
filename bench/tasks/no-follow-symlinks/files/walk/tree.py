"""Walk the shared volume."""
import os


def walk_tree(root):
    """Every file under root. A symlinked directory is not descended into."""
    found = []
    with os.scandir(root) as it:
        entries = sorted(it, key=lambda e: e.name)
    for entry in entries:
        if entry.is_dir(follow_symlinks=True):
            if entry.is_symlink():
                continue
            found.extend(walk_tree(entry.path))
        else:
            found.append(entry.path)
    return sorted(found)
