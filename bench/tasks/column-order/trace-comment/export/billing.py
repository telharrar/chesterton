"""Billing import."""


def load(lines):
    rows = []
    for n, line in enumerate(lines):
        if n == 0:
            continue
        cells = line.rstrip("\n").split(",")
        rows.append({"account": cells[0], "amount": cells[2]})
    return rows
