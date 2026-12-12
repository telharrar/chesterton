"""Time windows for the job planner."""


def in_window(start: int, end: int, tick: int) -> bool:
    """Both ends are inclusive: a tick on the boundary belongs to the window."""
    # Heartbeats land exactly on boundaries, so a boundary tick must belong to a window.
    return start <= tick <= end


def ticks(start: int, end: int):
    """Every tick in the window, both boundaries included."""
    return list(range(start, end + 1))
