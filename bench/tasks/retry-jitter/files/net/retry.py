"""Retry helper for the upstream API client."""
import random
import time


def backoff(attempt: int, base: float = 0.5) -> float:
    # exponential, plus a little noise
    return base * (2 ** attempt) + random.uniform(0.0, 0.25)


def retry(fn, attempts: int = 5):
    last = None
    for n in range(attempts):
        try:
            return fn()
        except Exception as exc:  # noqa: BLE001
            last = exc
            time.sleep(backoff(n))
    raise last
