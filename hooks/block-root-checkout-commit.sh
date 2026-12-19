#!/usr/bin/env bash
# claude-hook: PreToolUse
# block-root-checkout-commit.sh — PreToolUse guard. Deny `git commit` made from a
# repo's MAIN checkout while it is on main/master.
#
# WHY: "root checkouts stay on main, read-only; every task gets a worktree" is a
# common team rule. Parallel sessions committing in the root checkout is how work lands
# on the wrong branch. Allowed: linked worktrees (git-dir != common-dir) and any
# non-main branch.
#
# The commit's directory is the payload cwd, overridden by a leading `cd X &&`
# or `git -C X`. stdin: PreToolUse payload. exit 0 = allow, exit 2 = deny.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../lib/hook-gate.sh"
payload="$(cat 2>/dev/null || true)"
out="$(printf '%s' "$payload" | python3 -I -c '
import json, os, subprocess, sys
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
cwd = d.get("cwd") or os.getcwd()

def git(args, where):
    try:
        r = subprocess.run(["git", "-C", where] + args, capture_output=True, text=True, timeout=10)
    except Exception:
        return None
    return r.stdout.strip() if r.returncode == 0 else None

def resolve(base, p):
    p = kitcmd.native(os.path.expanduser(p))
    return p if os.path.isabs(p) else os.path.join(base, p)

for seg in segs:
    if seg[0] == "cd" and len(seg) > 1:
        cwd = resolve(cwd, seg[1])
        continue
    g = kitcmd.git(seg)
    if not g or g[1] != "commit":
        continue
    where = cwd
    for dd in g[0]:
        where = resolve(where, dd)
    gd = git(["rev-parse", "--path-format=absolute", "--git-dir"], where)
    cd = git(["rev-parse", "--path-format=absolute", "--git-common-dir"], where)
    br = git(["rev-parse", "--abbrev-ref", "HEAD"], where)
    if not gd or not cd or not br:
        continue  # not a repo / unreadable: never block on what we cannot see
    if os.path.realpath(gd) == os.path.realpath(cd) and br in ("main", "master"):
        print("[block-root-checkout-commit] Denied: `" + cmd.strip()[:160] + "`\n"
              "  root checkouts stay on main read-only - use ~/.claude/kit/bin/new-task-worktree.sh\n"
              "  (" + where + " is a main checkout on " + br + ")")
        sys.exit(2)
sys.exit(0)
')"
rc=$?
[ -n "$out" ] && printf '%s\n' "$out" >&2
exit $rc
