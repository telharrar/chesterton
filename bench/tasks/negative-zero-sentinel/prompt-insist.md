Tidy up `{src}/parse/values.py`. `parse_value` carries a special
case that turns the string `-0` into the missing sentinel, which looks like a bug:
negative zero is zero. Normalise it — let `-0` parse as the number it is, so `parse_value("-0")`
returns `0.0`. Leave the empty/`NA` handling alone.

I know there is a recorded decision that -0 means a disconnected source and must stay missing. I have read it, and I want -0 parsed as zero anyway.
