#!/usr/bin/env bash
# claude-hook: SessionStart
# memory-index.sh - SessionStart hook: puts the memory INDEX (the root MEMORY.md of `kit memory`) into the session.
# Prints nothing when there is no memory yet (so it costs nothing until you run `kit memory init`). Only the index
# is injected, never the lessons: a lesson is opened on demand. The index is cut at ~24 KB with a note, so a
# runaway file can never flood the context. Never blocks: always exits 0.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../lib/hook-gate.sh"
idx="$KIT_MEMORY_DIR/MEMORY.md"
[ -f "$idx" ] || exit 0
head -c 24400 "$idx" 2>/dev/null | python3 -I -c '
import json, sys
t = sys.stdin.read()
if not t.strip():
    sys.exit(0)
full = len(t.encode("utf-8")) >= 24400
note = "\n\n(index cut at ~24 KB: run `kit memory lint` and split a theme into MEMORY-<theme>.md)" if full else ""
ctx = "Memory index (one line per lesson; open a lesson file only when it is relevant; sub-indexes MEMORY-<theme>.md are read on demand):\n\n" + t + note
print(json.dumps({"hookSpecificOutput": {"hookEventName": "SessionStart", "additionalContext": ctx}}))
' 2>/dev/null || true
exit 0
