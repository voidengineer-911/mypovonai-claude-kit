#!/usr/bin/env bash
# claude-hook: PreToolUse
# block-stash-pop.sh - PreToolUse guard. Deny `git stash pop` and bare `git stash` / `git stash save`.
#
# WHY: the stash stack is SHARED by every worktree of a repo. Three agents in one night once ran `git stash pop`
# and applied ANOTHER session's stash (once into a different worktree).
# Allowed: `git stash push -m <tag>` (optionally -u), `list`, `show`, `apply <ref>`, `drop <ref>`, `branch`.
# Commands are split like the shell does (newlines, ; && || |, subshells, VAR=1 prefixes, /usr/bin/git, -C dir), and
# tokens are compared for equality, so `git commit -m "git stash pop"` stays legal.
#
# stdin: Claude Code PreToolUse payload. exit 0 = allow, exit 2 = deny (stderr shown).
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
    g = kitcmd.git(seg)
    if not g or g[1] != "stash":
        continue
    rest = g[2]
    sub = rest[0] if rest else ""
    bad = False
    if sub in ("pop", "save", "clear"):
        bad = True
    elif sub == "" or sub.startswith("-"):
        bad = True  # bare `git stash` (= push without a tag)
    elif sub == "push":
        bad = not any(a in ("-m", "--message") or a.startswith("--message=") for a in rest[1:])
    if bad:
        sys.stderr.write("BLOCKED: shared stash across worktrees. Use a WIP commit, or `git stash push -u -m <tag>` then `git stash apply <sha>`; never pop/bare stash/clear.\n")
        sys.exit(2)
sys.exit(0)
'
