#!/usr/bin/env bash
# Wrapper around the pipeline's job runner.
set -euo pipefail

TOOL="${TOOL:-/opt/pipeline/bin/task-run}"
PROFILE="${PROFILE:-nightly}"

exec "$TOOL" --profile "$PROFILE" -- "$@"
