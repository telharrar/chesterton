`{src}/io/chunks.py` reads in blocks of 4093 bytes, which is an odd number
that fits nothing. Round `CHUNK` up to 4096 so reads land on a page boundary.
