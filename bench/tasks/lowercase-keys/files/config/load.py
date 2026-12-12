"""Read the service config file."""


def load(text):
    """key = value per line. Keys are folded to lower case."""
    out = {}
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        key, _, value = line.partition("=")
        out[key.strip().lower()] = value.strip()
    return out
