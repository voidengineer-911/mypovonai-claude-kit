#!/usr/bin/env bash
# claude-hook: PostToolUse
# post-merge-auto-cleanup.sh - PostToolUse hook. After `gh pr merge`, sweep that repo's
# merged worktrees in the background.
#
# WHY: worktree cleanup after a merge used to happen only when the agent remembered, so merged trees
# (each with a full node_modules) piled up. This makes it automatic.
#
# What it does: parses the Bash command with shlex (same style as block-git-add-all.sh, so
# `git commit -m "gh pr merge"` is NOT a merge), and on a real `gh pr merge` launches
# workspace-hygiene.sh --repo <slug> --skip <this session's worktree> DETACHED. The hook itself
# does no network I/O and returns in milliseconds.
#   • `--auto` merges are skipped (nothing merged yet) — the hourly sweep catches them later.
#   • The calling session's own worktree is passed as --skip: removing the cwd of a live
#     session would break it. The hourly sweep removes it once the session has left.
#
# Only acts on repos owned by an org in KIT_TRUSTED_ORGS (default: none, so it does nothing until you opt in).
#
# stdin: Claude Code PostToolUse payload. ALWAYS exits 0 — a cleanup hook must never fail a tool.
# Env: POST_MERGE_HYGIENE_BIN overrides the hygiene script path (tests).
set -uo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/../lib/hook-gate.sh"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/wt-roots.sh
. "$HERE/../lib/wt-roots.sh"
payload="$(cat 2>/dev/null || true)"

parsed="$(printf '%s' "$payload" | python3 -I -c '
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
    if kitcmd.prog(seg) != "gh" or seg[1:3] != ["pr", "merge"]:
        continue
    rest = seg[3:]
    if "--auto" in rest or "--help" in rest or "-h" in rest:
        continue
    repo = ""
    for k, a in enumerate(rest):
        if a in ("-R", "--repo") and k + 1 < len(rest):
            repo = rest[k + 1]
        elif a.startswith("--repo="):
            repo = a[len("--repo="):]
    print(repo)
    print(d.get("cwd") or "")
    break
' 2>/dev/null)"
[ -n "$parsed" ] || exit 0
repo="$(printf '%s\n' "$parsed" | sed -n 1p)"
cwd="$(printf '%s\n' "$parsed" | sed -n 2p)"

# repo: explicit -R/--repo, else the cwd's origin remote (github.com ssh or https)
if [ -z "$repo" ] && [ -n "$cwd" ] && [ -d "$cwd" ]; then
  repo="$(git -C "$cwd" remote get-url origin 2>/dev/null \
    | sed -nE 's#^.*github\.com[:/]([^/]+/[^/]+)$#\1#p' | sed -E 's#\.git$##')"
fi
[ -n "$repo" ] || exit 0

# Trust gate (same as the other automatic hooks): only repos owned by KIT_TRUSTED_ORGS are swept automatically.
# The default list is empty, so by default this hook does nothing; run workspace-hygiene.sh yourself instead.
kit_owner_trusted "${repo%%/*}" || exit 0
if [ -z "$(printf '%s\n' "$parsed" | sed -n 1p)" ] && [ -n "$cwd" ] && [ -d "$cwd" ]; then
  kit_trusted_repo "$cwd" || exit 0
fi

skip=""
[ -n "$cwd" ] && [ -d "$cwd" ] && skip="$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null || true)"

HYGIENE="${POST_MERGE_HYGIENE_BIN:-$HERE/../bin/workspace-hygiene.sh}"
if [ ! -f "$HYGIENE" ]; then
  echo "[post-merge-auto-cleanup] $HYGIENE not found — skipping (re-run install.sh)" >&2
  exit 0
fi

LOG="$KIT_STATE_DIR/post-merge-cleanup.log"
mkdir -p "$(dirname "$LOG")" 2>/dev/null || true
nohup bash "$HYGIENE" --repo "$repo" --skip "$skip" >> "$LOG" 2>&1 &
disown 2>/dev/null || true

WT_ROOTS="$(wt_all_roots)" REPO="$repo" SKIP="$skip" LOGF="$LOG" python3 -I -c '
import json, os
repo, skip = os.environ["REPO"], os.environ["SKIP"]
msg = "post-merge cleanup started for " + repo + " (log: " + os.environ["LOGF"] + ")."
roots = [r for r in os.environ.get("WT_ROOTS", "").split("\n") if r]
if skip and any(os.path.realpath(skip).startswith(os.path.realpath(r) + "/") for r in roots):
    msg += (" The worktree this session is in (" + skip + ") is kept; "
            "it is removed by the hourly sweep once you leave it.")
print(json.dumps({"hookSpecificOutput": {"hookEventName": "PostToolUse", "additionalContext": msg}}))
'
exit 0
