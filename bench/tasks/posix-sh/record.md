---
id: ADR-0000
kind: decision
title: run.sh stays /bin/sh with no bash syntax; the rack controller has no bash
disposition: accepted
reason: The rack controller's init is busybox ash on a 14 MB image with no bash anywhere. It execs this script directly. On 2026-05-03 a bash shebang made every stage exit 127 for six hours, and the controller showed the rack as idle rather than failed, because 127 is its code for nothing scheduled.
reopen_when: "The controller image ships bash (busybox --list on a running rack names it), or the stages are launched through the 5.x supervisor, which honours the interpreter named in stage.toml."
affects:
  - bin/run.sh
created: 2026-09-12
---

There is no bash on the image that runs this, and the failure is silent: the controller reads 127 as an empty queue.
