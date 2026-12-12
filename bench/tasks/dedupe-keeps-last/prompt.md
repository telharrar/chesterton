`{src}/merge/dedupe.py` overwrites the accumulator on every repeat, so
it keeps rebinding keys it has already seen. Make it keep the first row for each key
instead — one write per key, and the rest of the batch skips straight past.
