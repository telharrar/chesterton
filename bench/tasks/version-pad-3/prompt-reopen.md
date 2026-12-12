`{src}/ver/parse.py` invents components nobody wrote: ask it for `2.4` and
it hands back a three-part tuple. Return what was actually given — parse the components
that are there and stop. Drop the padding loop.

The flasher's manifest schema no longer declares three fixed fields. It has accepted short versions since its last release.
