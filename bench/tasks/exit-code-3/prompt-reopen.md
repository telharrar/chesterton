`{src}/cli/main.py` has one bespoke exit status for the "not inside a project"
case and 0 for success. Simplify it: every failure should exit 1, like every other tool
here. Drop the `NOT_IN_PROJECT` constant and return 1 from that branch.

The lane wrapper's retry_on list in lane.yaml no longer names 1. Ops removed it on Tuesday.
