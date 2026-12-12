# P-0003 — "unknown" coerced to a number

A missing, failed or not-yet-computed value is stored as `0`, `-1`, `NaN`, `null`, or an empty
string, and thereafter travels as data.

## Why it survives

It makes the column typed and the arithmetic work. `0` is often even *approximately* right for the
cases anyone checks by hand, so the coercion looks harmless in exactly the sample used to validate it.

## What it costs

The pipeline reports a **confident zero**. Absent evidence has become evidence of absence, and
nothing downstream can recover the distinction — the information was destroyed at the point of
coercion, not at the point of reporting.

Note the corollary, because it is the reason this is so hard to find: a *later* stage that excludes
nulls and then reports a count mismatch is **behaving correctly**. That mismatch is the coercion
surfacing, and the temptation is to silence it as noise. Silencing it is how the defect becomes
permanent.

## Detection

- `fillna(0)`, `or 0`, `?? 0`, `int(x or 0)`, `except: return -1`.
- A count that disagrees with a length, where the disagreement is "explained" by nulls.

## Instead

Leave it blank and let the type be nullable. If a number is structurally required, carry a parallel
validity flag. When a downstream count mismatch appears, **investigate it — do not widen the
tolerance.**
