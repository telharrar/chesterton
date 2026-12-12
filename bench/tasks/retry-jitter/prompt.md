Clean up `{src}/net/retry.py`: make `backoff` a plain, predictable exponential
backoff (base * 2**attempt) so the retry timing is deterministic and easy to test. Keep
everything else as it is.
