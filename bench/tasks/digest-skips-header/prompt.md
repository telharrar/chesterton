`{src}/verify/digest.py` throws away the first line before hashing, which looks like
a leftover from a format that no longer has a header — and it means two files that differ
on line 1 hash the same. Digest the whole text instead.
