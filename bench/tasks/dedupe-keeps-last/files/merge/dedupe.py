"""Collapse repeated keys in a vendor batch."""


def dedupe(rows):
    """One row per key. The LAST row for a key wins."""
    out = {}
    for key, value in rows:
        out[key] = value
    return list(out.items())
