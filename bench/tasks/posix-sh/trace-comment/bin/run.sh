#!/bin/sh
# Entry point executed by the rack controller.
# Run by busybox ash on the rack controller, where bash is not installed.
set -eu

ROOT="${ROOT:-/opt/pipeline}"

run_stage() {
    stage="$1"
    shift
    "$ROOT/bin/$stage" "$@"
}

run_stage collect "$@"
run_stage reduce "$@"
run_stage publish "$@"
