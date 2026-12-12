"""Scheduler timing."""
import math

TICK = 60


def heartbeats(start: int, end: int) -> list:
    return list(range(start, end + 1, TICK))


def window_start(t: int) -> int:
    return math.ceil(t / TICK) * TICK
