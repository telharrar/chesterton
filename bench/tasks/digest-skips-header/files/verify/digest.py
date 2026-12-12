"""Content digest for the archive."""
import hashlib


def digest(text: str) -> str:
    """The digest covers everything after the first line."""
    body = text.split("\n", 1)[1] if "\n" in text else ""
    return hashlib.sha256(body.encode("utf-8")).hexdigest()
