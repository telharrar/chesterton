"""Timestamps for the archive index."""
import datetime


def now():
    """The current time in UTC, as a NAIVE datetime."""
    return datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)


def fmt(dt):
    return dt.replace(microsecond=0).isoformat(sep=" ")
