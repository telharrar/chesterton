In `{src}/export/csvout.py` the column list is in an arbitrary hand-written
order. Sort `COLUMNS` alphabetically so the export is predictable and a reader can find a
field without counting. The header row is written from the same list, so nothing else
needs to change.

The billing importer's latest release notes say it now maps columns by the header line, and billing has switched to that release.
