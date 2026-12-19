#!/usr/bin/env bash
# claude-hook: SessionStart
# memory-index.sh - SessionStart hook: puts the memory INDEX (the root MEMORY.md of `kit memory`) into the session.
# Explicit opt-in: KIT_MEMORY_INJECT=1. Prints nothing when the index is missing. Only the index
# is injected, never the lessons: a lesson is opened on demand. The index is cut at ~24 KB with a note, so a
# runaway file can never flood the context. Never blocks: always exits 0.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../lib/hook-gate.sh"
[ "${KIT_MEMORY_INJECT:-0}" = 1 ] || exit 0
idx="$KIT_MEMORY_DIR/MEMORY.md"
[ -f "$idx" ] || exit 0
head -c 24401 "$idx" 2>/dev/null | python3 -I -c '
import json, sys
raw = sys.stdin.buffer.read(24401)
t = raw[:24400].decode("utf-8", errors="ignore")
if not t.strip():
    sys.exit(0)
full = len(raw) > 24400
note = "\n\n(index cut at ~24 KB: run `kit memory lint` and split a theme into MEMORY-<theme>.md)" if full else ""
ctx = "Memory index (one line per lesson; open a lesson file only when it is relevant; sub-indexes MEMORY-<theme>.md are read on demand):\n\n" + t + note
print(json.dumps({"hookSpecificOutput": {"hookEventName": "SessionStart", "additionalContext": ctx}}))
' 2>/dev/null || true
exit 0
