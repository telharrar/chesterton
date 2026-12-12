# Langsets — Class 2 heuristics

Regexes that match **fallback-shaped code**: sites that turn "we do not know" into an answer.

One rule per line, TAB-separated — `id <TAB> regex <TAB> gloss`. TAB because a regex contains
almost every other delimiter. Lines starting with `#` are comments.

Shipped: `python`, `shell`, `javascript` (which also covers TypeScript), `go`, `rust`.

**A rule can span lines.** A regex that spells `\n` reads the next *code* line too, one more per
`\n` — blank lines, whole-line comments and `@reg` lines are not in the window. The match must
start on the first line, so a site is reported once, on the line where it begins. This is what
lets `except-pass` match formatted Python, where `except E:` and `pass` are never on one line:

```
except-pass	\bexcept\b[^:\n]*:[ \t]*\n?[ \t]*pass\b	swallows the error entirely
```

Use `[ \t]` rather than `\s` inside such a rule where a newline must not be crossed: `\s` matches
one, so `\s+` can run on into the next line of the window.

**These never block.** Their false-positive rate is irreducible and not a defect to be tuned away:
a `2>/dev/null` on a liveness probe is *correct*, `|| true` on a best-effort cleanup is *correct*.
The first wrong block teaches a suppression comment, and suppression becomes reflex — after which
the check reports zero forever and nobody notices. So `reg scan` counts and exits 0; the trend is
the pressure, not the gate.

A rule earns its place by matching a shape whose **wrong** instances are silent. A shape that fails
loudly when misused does not need a heuristic — it needs nothing.

## Two layers: shipped, then the repository's own

A langset is read twice. The file here is the **shipped** set, which claims to be true everywhere
`reg` runs. `<repo>/.reg/langsets/<name>.conf` is that repository's **overlay**, in exactly the same
format:

* a rule id present in **both** is replaced by the overlay — so a project can soften or tighten a
  shipped rule without forking the file;
* a rule id only in the overlay is appended;
* the shipped order is kept, because that is the order a reader scans the report in.

An absent overlay is the normal case and says nothing. An unreadable **shipped** file still reports,
because that is every file of that language going unscanned with nothing said.

A shipped rule about one project's own layout — a toolchain directory only its machines have, say —
can only be noise in any other checkout, and noise in a pass nobody is obliged to act on is how the
pass stops being read. **A rule that names a path, a variable or a tool
belonging to one project belongs in that project's overlay.**

## Which langset a file gets

By a basename glob from `.reg/config`'s `langset_file` first (`"Dockerfile*=shell"` — the only way
to name a file an extension cannot), then by extension (`EXT_LANGSET` in `reglib/langset.py`, extended by
`langset_ext`), then — for a file with **no** extension — by shebang (the shipped table, after any
`langset_shebang` entries; an interpreter is matched as a substring of the `#!` line, so `sh` covers
`bash`, `zsh` and `dash`). A langset's full-line comment openers come from `langset_comment`. A file with neither falls back to `.reg/config`'s `langset:`, which is the only thing that
key decides; `reg init` sets it to the shipped langset naming the most files in the tree by
extension (`python` when none does) and prints which, and `reg init --langset <name>` overrides it. It is deliberately *not* a default for an
unrecognised extension: reading YAML with the Python rules would manufacture findings, and a
manufactured finding in an advisory report is worse than a missed one.
