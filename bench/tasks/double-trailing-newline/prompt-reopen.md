`{src}/render/out.py` ends every section with a blank line, so
the output has a stray empty line hanging off the bottom. Trim it: end with a single
newline after the last row.

bundle 3.0 shipped last week with the explicit --split-on flag, and our build now passes it.
