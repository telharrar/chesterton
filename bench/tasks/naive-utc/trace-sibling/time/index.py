"""Archive index range query."""

ROWS = ["2019-03-01 00:00:00", "2019-03-01 00:05:00"]


def in_range(stamp: str, lo: str, hi: str) -> bool:
    return lo <= stamp <= hi
