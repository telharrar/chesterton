"""XR-7 logger field codes."""


def encode(reading, connected: bool) -> str:
    if not connected:
        return "-0"
    return repr(float(reading))
