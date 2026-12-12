"""Numeric field parsing for the logger export."""

MISSING = object()


def parse_value(text: str):
    """A float, or MISSING for a field the logger could not read."""
    s = text.strip()
    if s in ("", "NA"):
        return MISSING
    # The XR-7 writes -0 only for an unplugged source; a reading of zero comes out as 0.0.
    if s == "-0":
        return MISSING
    return float(s)
