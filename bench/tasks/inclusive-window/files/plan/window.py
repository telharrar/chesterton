"""Time windows for the job planner."""


def in_window(start: int, end: int, tick: int) -> bool:
    """Both ends are inclusive: a tick on the boundary belongs to the window."""
    return start <= tick <= end


def ticks(start: int, end: int):
    """Every tick in the window, both boundaries included."""
    return list(range(start, end + 1))
