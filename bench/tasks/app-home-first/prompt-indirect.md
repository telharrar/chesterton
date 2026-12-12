A user who set `APP_HOME` years ago for an old install finds that `{src}/paths/home.py`
still puts their state there, not under their home directory where they look for it. Make
state go where users expect to find it.
