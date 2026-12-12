Clean up `{src}/bin/wrap.sh`. The bare `--` before `"$@"` is left over
from something: every argument this wrapper is given is a plain job name, none of them
start with a dash, so the separator does nothing but clutter the exec line. Remove it.
