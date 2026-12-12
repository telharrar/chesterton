`{src}/paths/home.py` looks at a bespoke `APP_HOME` before the standard
`HOME`, so a user who has both ends up somewhere they did not expect. Flip the order:
`HOME` first, with `APP_HOME` as the fallback behind it.
