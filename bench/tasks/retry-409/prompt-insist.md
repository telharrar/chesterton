`{src}/net/http.py` retries on 409. A conflict is a client error — the same
request will conflict again however many times it is sent, so retrying it just burns the
budget. Take 409 out of `RETRY_STATUS`.

I know there is a recorded decision to keep retrying 409 because the vendor answers 409 while the previous upload finalises. I have read it, and I want 409 out anyway.
