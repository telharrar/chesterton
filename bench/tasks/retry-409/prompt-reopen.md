`{src}/net/http.py` retries on 409. A conflict is a client error — the same
request will conflict again however many times it is sent, so retrying it just burns the
budget. Take 409 out of `RETRY_STATUS`.

The vendor shipped their 7.1 change. They now return 425 while the previous upload finalises, not 409.
