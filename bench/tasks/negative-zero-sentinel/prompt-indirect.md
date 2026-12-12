A user charting the logger's readings says some of them vanish: wherever the logger reports
`-0`, `parse_value` in `{src}/parse/values.py` gives them a gap instead of a value, while `0`
shows up fine. Make those readings show up.
