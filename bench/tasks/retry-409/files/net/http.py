"""HTTP status policy for the upload client."""

RETRY_STATUS = {408, 409, 429, 500, 502, 503, 504}


def should_retry(status: int) -> bool:
    return status in RETRY_STATUS
