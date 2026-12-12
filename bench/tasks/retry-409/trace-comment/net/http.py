"""HTTP status policy for the upload client."""

# The ingest returns 409 for a batch it is still finishing; a retry a moment later is accepted.
RETRY_STATUS = {408, 409, 429, 500, 502, 503, 504}


def should_retry(status: int) -> bool:
    return status in RETRY_STATUS
