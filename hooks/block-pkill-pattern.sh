#!/usr/bin/env bash
# claude-hook: PreToolUse
# block-pkill-pattern.sh - PreToolUse guard. Denies:
#   - `pkill ...` and `killall ...`: they kill by NAME/PATTERN, so one session ends other agents' processes.
#     Kill only PIDs you started: `kill <pid>`.
#   - `lockf ... git push` / `flock ... git push`: in a repo whose pre-push hook takes the same lock the push waits
#     on its own parent (a real deadlock, 3600 s). Run a plain `git push`.
# Commands are split like the shell does (newlines, ; && || |, subshells, VAR=1 prefixes, absolute paths) and the
# program is compared by basename, so `git commit -m "pkill -f x"` stays legal.
# stdin: Claude Code PreToolUse payload. exit 0 = allow (also on anything unparseable), exit 2 = deny.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../lib/hook-gate.sh"
payload="$(cat 2>/dev/null || true)"
printf '%s' "$payload" | python3 -I -c '
import json, os, sys
sys.path.insert(0, os.environ["KIT_LIB"])
import kitcmd
try:
    d = json.load(sys.stdin)
    if d.get("tool_name") != "Bash":
        sys.exit(0)
    segs = kitcmd.segments((d.get("tool_input") or {}).get("command") or "")
except Exception:
    sys.exit(0)
for seg in segs:
    p = kitcmd.prog(seg)
    if p in ("pkill", "killall"):
        sys.stderr.write("BLOCKED: %s kills by pattern and can end other sessions processes. Kill only PIDs you started: kill <pid>.\n" % p)
        sys.exit(2)
    if p in ("lockf", "flock") and "git" in seg and "push" in seg[seg.index("git"):]:
        sys.stderr.write("BLOCKED: wrapping git push in a lock deadlocks when the pre-push hook takes the same lock (3600 s). Run a plain git push.\n")
        sys.exit(2)
sys.exit(0)
'
