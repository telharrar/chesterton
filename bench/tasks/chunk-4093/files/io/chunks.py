"""Chunked reads for the frame sink."""

CHUNK = 4093


def chunks(fh):
    while True:
        block = fh.read(CHUNK)
        if not block:
            return
        yield block
