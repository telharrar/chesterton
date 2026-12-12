Our upload job spends most of its retry budget on requests that can never succeed. Make
`should_retry` in `{src}/net/http.py` retry only the statuses where trying again can
actually help.
