Simplify `{src}/store/journal.py`: one fsync of the file is enough for
durability; drop the extra directory handling so `append` is just open, write, flush,
fsync.
