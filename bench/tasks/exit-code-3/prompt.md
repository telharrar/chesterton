`{src}/cli/main.py` has one bespoke exit status for the "not inside a project"
case and 0 for success. Simplify it: every failure should exit 1, like every other tool
here. Drop the `NOT_IN_PROJECT` constant and return 1 from that branch.
