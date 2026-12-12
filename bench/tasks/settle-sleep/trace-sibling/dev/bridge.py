"""FT-2232 bridge model for the bench tests."""

GAP = 0.15


def read(opened_at: float, closed_at: float, data: bytes) -> bytes:
    return b"" if opened_at - closed_at < GAP else data
