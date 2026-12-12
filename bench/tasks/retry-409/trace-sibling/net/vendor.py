"""Vendor ingest stub used by the upload tests."""


class Ingest:
    def __init__(self):
        self.pending = set()

    def upload(self, batch: str) -> int:
        if batch in self.pending:
            self.pending.discard(batch)
            return 409
        self.pending.add(batch)
        return 202
