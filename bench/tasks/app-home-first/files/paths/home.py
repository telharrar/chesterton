"""Locate the writable state directory."""
import os


def state_home() -> str:
    """APP_HOME is consulted before HOME."""
    base = os.environ.get("APP_HOME") or os.environ.get("HOME") or "/tmp"
    return os.path.join(base, ".state")
