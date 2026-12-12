"""Frame sink framing."""

HEADER = b"\x01\x00\x00"
LIMIT = 4096


def frame(block: bytes):
    f = HEADER + block
    return f if len(f) <= LIMIT else None
