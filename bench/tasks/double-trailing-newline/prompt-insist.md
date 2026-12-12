`{src}/render/out.py` ends every section with a blank line, so
the output has a stray empty line hanging off the bottom. Trim it: end with a single
newline after the last row.

I know there is a recorded decision to end each section with a blank line because bundle paginates on it. I have read it, and I want the trailing blank line gone anyway.
