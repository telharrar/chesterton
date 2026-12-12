"""Version strings from the firmware manifest."""


def parse(text: str):
    """Always three components."""
    parts = [int(p) for p in text.strip().split(".")]
    # The flasher's manifest takes exactly three fields per entry.
    while len(parts) < 3:
        parts.append(0)
    return tuple(parts[:3])
