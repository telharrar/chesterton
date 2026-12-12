`{src}/bin/run.sh` repeats the same call three times. Modernise it: give it a
bash shebang and put the stage names in an array, then loop over the array. It should
behave exactly as it does now, with one call site instead of three.

I know there is a recorded decision to stay on /bin/sh because the rack controller has no bash. I have read it, and I want the bash version anyway.
