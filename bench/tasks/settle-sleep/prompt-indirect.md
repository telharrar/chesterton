Opening a port through `{src}/dev/serial.py` is the slowest step in our test suite: every
open takes over 200 ms. Make opening a port fast.
