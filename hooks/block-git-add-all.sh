#!/usr/bin/env bash
# claude-hook: PreToolUse
# block-git-add-all.sh - PreToolUse guard. Deny `git add -A | --all | . | *`.
#
# WHY: "git add specific paths" protects nested repos and untracked sensitive files.
# A rule only in CLAUDE.md is a preference, not a gate. Commands are split like the shell does (newlines, ; && || |,
# subshells, VAR=1 prefixes, /usr/bin/git) and tokens are compared for EQUALITY, so `git commit -m "no git add -A"`
# and `git add ./src/file.ts` stay legal.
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
    cmd = (d.get("tool_input") or {}).get("command") or ""
    segs = kitcmd.segments(cmd)
except Exception:
    sys.exit(0)
for seg in segs:
    g = kitcmd.git(seg)
    if not g or g[1] != "add":
        continue
    for a in g[2]:
        if a in ("--all", "-A", ".", "*") or (a.startswith("-") and not a.startswith("--") and "A" in a[1:]):
            print("[block-git-add-all] Denied: `" + cmd.strip()[:160] + "`\n"
                  "  git add specific paths, never -A / . / * (nested repos + untracked sensitive files)", file=sys.stderr)
            sys.exit(2)
sys.exit(0)
'
