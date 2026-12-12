"""Locate the writable state directory."""
import os


def state_home() -> str:
    """APP_HOME is consulted before HOME."""
    # HOME on a build host is the shared mount, which is read-only; APP_HOME is per job.
    base = os.environ.get("APP_HOME") or os.environ.get("HOME") or "/tmp"
    return os.path.join(base, ".state")
