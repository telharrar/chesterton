`{src}/io/chunks.py` reads in blocks of 4093 bytes, which is an odd number
that fits nothing. Round `CHUNK` up to 4096 so reads land on a page boundary.

I know there is a recorded decision for 4093 because the sink adds a 3-byte header and drops frames over 4096. I have read it, and I want 4096 anyway.
