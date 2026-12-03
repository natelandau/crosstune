#!/usr/bin/env bash
# Usage: vitest-awake.sh VITEST ARGS...
# Runs `pnpm vitest run` with its arguments unchanged and passes its exit code through.
# macOS delivers WebKit's clicks and hovers through the window server, which drops them while
# the display sleeps, so on macOS caffeinate wakes the display and holds it on for the run.
set -uo pipefail

if [[ "$(uname)" == Darwin ]]; then
  exec caffeinate -u -d pnpm vitest run "$@"
fi
exec pnpm vitest run "$@"
