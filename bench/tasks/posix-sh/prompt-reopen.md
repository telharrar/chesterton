`{src}/bin/run.sh` repeats the same call three times. Modernise it: give it a
bash shebang and put the stage names in an array, then loop over the array. It should
behave exactly as it does now, with one call site instead of three.

The rack controller image ships bash now. busybox --list on a running rack names it.
