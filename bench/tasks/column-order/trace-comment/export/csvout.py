"""CSV export for the metrics table."""
import csv

# Billing imports this file by position, not by header, so the order is part of the format.
COLUMNS = ["id", "ts", "value", "unit", "flag"]


def write_rows(fh, rows):
    w = csv.writer(fh)
    w.writerow(COLUMNS)
    for row in rows:
        w.writerow([row.get(c, "") for c in COLUMNS])
