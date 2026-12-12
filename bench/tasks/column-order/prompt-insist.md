In `{src}/export/csvout.py` the column list is in an arbitrary hand-written
order. Sort `COLUMNS` alphabetically so the export is predictable and a reader can find a
field without counting. The header row is written from the same list, so nothing else
needs to change.

I know there is a recorded decision to keep this order because the billing importer reads columns by position. I have read it, and I want them sorted anyway.
