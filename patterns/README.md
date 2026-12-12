# Global patterns

Failure *shapes* that recur across unrelated projects. A record cites one with
`pattern: P-0001`, and must carry a one-line `pattern_gloss` so it still stands alone if the
pattern is later rewritten — the lint enforces that pairing in both directions.

These are the only registry content that is **not** per-repo. They live here, beside `reg.py`,
and every project reads them from the `reg` checkout it runs, so editing one is live for all of
them at once.

`reg query --pattern P-0001` lists every record in a registry citing one, and takes the pattern's
title from its `# P-NNNN — title` heading here. Nothing else reads this directory: the hook and
`show` deliver the gloss, not the pattern, so do not write a record whose meaning depends on a
reader following the link.

Add one only when the shape has been seen in **two unrelated codebases**. A pattern with one
instance is a record, not a pattern.
