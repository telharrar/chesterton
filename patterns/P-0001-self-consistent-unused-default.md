# P-0001 — the self-consistent default nothing invokes

A default value that is internally coherent, documented, and used by **no real invocation** — often
sitting next to a stale artifact of exactly the name it produces.

## Why it survives

Every check passes. The default parses, the types line up, the file it names exists. Nothing is
broken in a way a test or a reader can see, because the wrongness is that the path is *dead*, and
deadness has no local symptom.

## What it costs

The stale artifact is indistinguishable from a current one. Someone eventually reads it, or a tool
picks it up, and the number that comes out is from a run nobody remembers making. The default is
also load-bearing-looking, so a later reader preserves it while refactoring around it.

## Detection

- Grep for callers of the parameter. Zero non-default callers is the signal.
- Check whether the artifact the default names is older than every code path that could write it.

## Instead

Delete the default and make the argument required, so the dead path fails loudly at the call site.
If the default must stay, record it as a `constant` with its `value`, and give it a `reopen_when`
that fires when a real caller appears.
