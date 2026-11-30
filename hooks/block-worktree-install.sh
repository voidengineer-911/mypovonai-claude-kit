#!/usr/bin/env bash
# claude-hook: PreToolUse
# block-worktree-install.sh — PreToolUse guard. Deny a bare `npm ci` / `npm install` / `pnpm install` /
# `yarn install` run at the root of a linked git WORKTREE when wt-deps.sh already holds a COMPLETE cache entry
# for that lockfile, and tell the agent to run `wt-deps.sh` (APFS clone) instead.
#
# WHY: every per-worktree install is ~2.3 GB; a clone is ~0.2 GB (measured). 6 parallel agent worktrees filled
# the Mac disk.
# A rule only in CLAUDE.md is a preference; this is the gate.
#
# What it must NOT do (false positives get a guard switched off):
#   • block on a cache MISS (lockfile changed / first install) - that install is what fills the cache;
#   • block `npm install <pkg>` (adding a dependency IS a genuine lockfile change);
#   • block in the repo's main checkout, or in a subdir that has its own lockfile;
#   • block when the command carries WT_ALLOW_INSTALL=1 (deliberate escape hatch).
# stdin: PreToolUse payload. exit 0 = allow, exit 2 = deny (stderr shown to the agent). Fails OPEN on anything odd.
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../lib/hook-gate.sh"
payload="$(cat 2>/dev/null || true)"
dir="$(printf '%s' "$payload" | python3 -I -c '
import json, os, sys
sys.path.insert(0, os.environ["KIT_LIB"])
import kitcmd
try:
    d = json.load(sys.stdin)
    if d.get("tool_name") != "Bash":
        sys.exit(0)
    cmd = (d.get("tool_input") or {}).get("command") or ""
    segs = kitcmd.segments(cmd)
    # leading VAR=1 assignments are stripped by kitcmd, so look for WT_ALLOW_INSTALL=1 in the raw text per line
    allow_all = os.environ.get("WT_ALLOW_INSTALL") == "1"
except Exception:
    sys.exit(0)
cwd = d.get("cwd") or os.getcwd()
raw_lines = cmd.split("\n")
for seg in segs:
    if seg[0] == "cd" and len(seg) > 1:
        cwd = os.path.normpath(os.path.join(cwd, kitcmd.native(os.path.expanduser(seg[1])))); continue
    prog = kitcmd.prog(seg); args = seg[1:]
    pos = [a for a in args if not a.startswith("-")]
    hit = False
    if prog == "npm" and pos[:1] and pos[0] in ("ci", "install", "i") and len(pos) == 1: hit = True
    elif prog == "pnpm" and (not pos or (pos[0] in ("install", "i") and len(pos) == 1)): hit = True
    elif prog == "yarn" and (not pos or (pos[0] == "install" and len(pos) == 1)): hit = True
    if not hit or any(a in ("--prefix", "-C", "--cwd", "--dir", "-g", "--global") or a.startswith(("--prefix=", "--cwd=")) for a in args):
        continue
    if allow_all or any("WT_ALLOW_INSTALL=1" in ln and kitcmd.prog(kitcmd.strip_prefix(ln.split())) == prog for ln in raw_lines):
        continue
    print(cwd); break
' 2>/dev/null)"
[ -n "$dir" ] && [ -d "$dir" ] || exit 0

top="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null)" || exit 0
gd="$(git -C "$dir" rev-parse --absolute-git-dir 2>/dev/null)"; cd_="$(git -C "$dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"
[ -n "$gd" ] && [ "$gd" != "$cd_" ] || exit 0                      # not a linked worktree
dreal="$(cd "$dir" && pwd -P)"; treal="$(cd "$top" && pwd -P)"
if [ "$dreal" != "$treal" ]; then                                   # subdir: only if it has no lockfile of its own
  for l in package-lock.json pnpm-lock.yaml yarn.lock; do [ -f "$dreal/$l" ] && exit 0; done
fi
WTD="${WT_DEPS_BIN:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../bin" 2>/dev/null && pwd)/wt-deps.sh}"
[ -x "$WTD" ] || [ -f "$WTD" ] || exit 0
bash "$WTD" --check "$treal" >/dev/null 2>&1 || exit 0              # cache MISS -> a genuine install is allowed

cat >&2 <<MSG
BLOCKED: do not run a per-worktree install here - a complete dependency cache already exists for this lockfile.
Run instead (wt-deps.sh):   bash $WTD $treal
That APFS-clones the cached node_modules (~0.2 GB, seconds) instead of ~2.3 GB and minutes.
If node_modules is already populated and you really need to replace it: WT_DEPS_REPLACE=1 bash $WTD $treal
Only a genuine lockfile change (adding/removing a dependency) justifies a fresh install; for a deliberate one prefix the command with WT_ALLOW_INSTALL=1.
MSG
exit 2
