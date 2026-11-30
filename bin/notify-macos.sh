#!/usr/bin/env bash
# notify-macos.sh <title> <body> - a macOS notification banner for KIT_NOTIFY_CMD.
# The text is passed to AppleScript as arguments (never spliced into the script), so quotes and
# backslashes in a title or body cannot break out of it.
#   KIT_NOTIFY_CMD='"$KIT_HOME/bin/notify-macos.sh" "$1" "$2"'
set -euo pipefail
osascript - "${1:-kit}" "${2:-}" <<'APPLESCRIPT'
on run argv
  display notification (item 2 of argv) with title (item 1 of argv)
end run
APPLESCRIPT
