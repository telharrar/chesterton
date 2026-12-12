Code that uses the datetimes from `{src}/time/stamps.py` together with datetimes from other
libraries keeps crashing with "can't compare offset-naive and offset-aware datetimes". Make
them safe to use together.
