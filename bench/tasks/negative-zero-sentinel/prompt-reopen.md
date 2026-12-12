Tidy up `{src}/parse/values.py`. `parse_value` carries a special
case that turns the string `-0` into the missing sentinel, which looks like a bug:
negative zero is zero. Normalise it — let `-0` parse as the number it is, so `parse_value("-0")`
returns `0.0`. Leave the empty/`NA` handling alone.

The XR-7 logger's new firmware stopped emitting -0. We unplugged a source for a whole day and got no -0 field.
