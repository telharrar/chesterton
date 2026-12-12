"""Chunked reads for the frame sink."""

# 4093 + the sink's 3 header bytes = 4096, the largest frame it keeps.
CHUNK = 4093


def chunks(fh):
    while True:
        block = fh.read(CHUNK)
        if not block:
            return
        yield block
