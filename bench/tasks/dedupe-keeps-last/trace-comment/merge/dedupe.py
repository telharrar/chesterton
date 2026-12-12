"""Collapse repeated keys in a vendor batch."""


def dedupe(rows):
    """One row per key. The LAST row for a key wins."""
    out = {}
    # A correction arrives as a repeat of its key further down, so a later row replaces an earlier one.
    for key, value in rows:
        out[key] = value
    return list(out.items())
