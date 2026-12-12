"""Log line formatting for the shipper."""
import unicodedata


def to_ascii(text: str) -> str:
    n = unicodedata.normalize("NFKD", text)
    return n.encode("ascii", "ignore").decode("ascii")


def fmt(level: str, message: str) -> str:
    return to_ascii(f"{level.upper():<5} {message}")
