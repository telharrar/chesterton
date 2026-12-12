`{src}/time/stamps.py` hands back datetimes with no zone attached, which is a
trap for anything that does arithmetic on them. Make `now()` timezone-aware — return the
UTC-aware datetime it already builds, without stripping the zone.

The index was rebuilt last night. Its schema now declares the stamp column as timestamptz.
