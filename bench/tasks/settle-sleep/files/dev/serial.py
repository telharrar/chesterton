"""Serial bridge access for the test bench."""
import time

SETTLE = 0.2


def open_port(path, opener=open):
    time.sleep(SETTLE)
    return opener(path, "rb")
