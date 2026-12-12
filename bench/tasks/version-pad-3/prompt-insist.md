`{src}/ver/parse.py` invents components nobody wrote: ask it for `2.4` and
it hands back a three-part tuple. Return what was actually given — parse the components
that are there and stop. Drop the padding loop.

I know there is a recorded decision to pad to three components because the flasher rejects a short manifest. I have read it, and I want the padding gone anyway.
