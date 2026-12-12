`{src}/walk/tree.py` silently drops anything reached through a symlinked
directory, so a project that lives behind a link is simply missing from the result.
Make the walk descend into linked directories as well: drop the `is_symlink` branch
that skips them.
