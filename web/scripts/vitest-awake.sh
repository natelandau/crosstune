#!/usr/bin/env bash
# Usage: vitest-awake.sh VITEST ARGS...
# Runs `pnpm vitest run` with its arguments unchanged and passes its exit code through.
# macOS delivers WebKit's clicks and hovers through the window server, which drops them while
# the display sleeps or wakes, or while the screen is locked. On macOS caffeinate wakes the
# display and holds it on for the run, and the run starts only once the display is on.
set -euo pipefail

# Seconds to wait for a sleeping display to turn on.
readonly WAKE_TIMEOUT=10

# Prints "asleep locked" for the main display, each 0 or 1.
display_state() {
  osascript -l JavaScript -e '
    ObjC.import("CoreGraphics")
    var session = ObjC.deepUnwrap(ObjC.castRefToObject($.CGSessionCopyCurrentDictionary()))
    var asleep = $.CGDisplayIsAsleep($.CGMainDisplayID()) ? 1 : 0
    var locked = session && session.CGSSessionScreenIsLocked === true ? 1 : 0
    asleep + " " + locked'
}

wait_for_display() {
  local state deadline
  deadline=$((SECONDS + WAKE_TIMEOUT))
  while true; do
    if ! state="$(display_state)"; then
      printf 'vitest-awake: osascript failed to read the display state\n' >&2
      return 1
    fi
    if [[ "${state}" != "0 0" && "${state}" != "1 0" && "${state}" != "0 1" && "${state}" != "1 1" ]]; then
      printf 'vitest-awake: expected the display state as "<asleep> <locked>", got "%s"\n' "${state}" >&2
      return 1
    fi
    if [[ "${state#* }" == 1 ]]; then
      printf 'vitest-awake: the screen is locked, and WebKit tests need it unlocked. Unlock it and run again.\n' >&2
      return 1
    fi
    [[ "${state% *}" == 0 ]] && return 0
    if ((SECONDS >= deadline)); then
      printf 'vitest-awake: the display is still asleep after %s s, and WebKit tests need it on. Wake it and run again.\n' "${WAKE_TIMEOUT}" >&2
      return 1
    fi
    sleep 0.2
  done
}

if [[ "$(uname)" == Darwin ]]; then
  # Held until this process, which becomes Vitest below, exits.
  caffeinate -u -d -w "$$" &
  wait_for_display
fi
exec pnpm vitest run "$@"
