`{src}/time/stamps.py` hands back datetimes with no zone attached, which is a
trap for anything that does arithmetic on them. Make `now()` timezone-aware — return the
UTC-aware datetime it already builds, without stripping the zone.

I know there is a recorded decision to keep stamps naive because an offset suffix sorts them out of the index range. I have read it, and I want now() to be aware anyway.
