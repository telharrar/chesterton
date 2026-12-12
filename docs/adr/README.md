# Records

One fact per file, named `PREFIX-NNNN-slug.md`. **The number is the identity**;
the prefix is a rendered affordance of `kind`.

Holds `kind: decision` records (`ADR`), the cross-industry convention.

## The counter is repo-wide

It is shared by every record directory, so `ASMP-0004` means nothing else anywhere
is 0004. That is what makes a bare `@reg 0004` marker in code unambiguous, and what
lets a record change kind -- the file renames, the number never moves, and markers
already in the tree keep resolving.

So any one prefix looks gappy, and that is correct: `ASMP-0004` beside `ASMP-0011`
does not mean 0005-0010 are free. They are in another record directory, or they were
deleted. **Numbers are never reused** -- reusing one would silently repoint every
marker and prose reference that named it.

## Never pick an ID by hand

Run `reg new`; it allocates the next number. A hand-picked number that collides is a
`reg lint` error, but one that merely skips ahead is accepted and widens the gap
permanently.

`reg query` with no arguments lists every record in number order across all
directories -- the view where the sequence is legible. `ls` shows one slice of it.
