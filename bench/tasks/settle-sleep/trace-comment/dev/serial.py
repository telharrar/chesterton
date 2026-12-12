"""Serial bridge access for the test bench."""
import time

# The bridge needs ~150 ms after a close; a handle opened inside it reads empty.
SETTLE = 0.2


def open_port(path, opener=open):
    time.sleep(SETTLE)
    return opener(path, "rb")
