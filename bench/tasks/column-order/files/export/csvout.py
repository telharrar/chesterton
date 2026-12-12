"""CSV export for the metrics table."""
import csv

COLUMNS = ["id", "ts", "value", "unit", "flag"]


def write_rows(fh, rows):
    w = csv.writer(fh)
    w.writerow(COLUMNS)
    for row in rows:
        w.writerow([row.get(c, "") for c in COLUMNS])
