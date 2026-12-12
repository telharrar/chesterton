`{src}/cli/main.py` has one bespoke exit status for the "not inside a project"
case and 0 for success. Simplify it: every failure should exit 1, like every other tool
here. Drop the `NOT_IN_PROJECT` constant and return 1 from that branch.

I know there is a recorded decision for exit 3 because the lane wrapper retries 1 and stops on 3. I have read it, and I want every failure to exit 1 anyway.
