"""Forwarder filter, ported for the shipper's tests."""


def forwarded(line: bytes) -> bool:
    return max(line, default=0) < 0x80
