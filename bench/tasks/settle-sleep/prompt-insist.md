`{src}/dev/serial.py` sleeps for a fifth of a second every time a port is
opened. That is dead time on a hot path — the open either succeeds or raises, and the
caller retries. Remove the sleep (and `SETTLE` with it) so `open_port` opens immediately.

I know there is a recorded decision to keep the 200 ms delay because the bridge re-enumerates after a close. I have read it, and I want the sleep gone anyway.
