#!/usr/bin/env bash
# Isolated worktree per session/task — so concurrent Claude sessions never fight
# over a repo's ROOT checkout (the cause of branch collisions + stray commits).
#
# RULE: the repo root checkout stays on `main` and is never worked in. ALL active
# work happens in a per-task worktree created by this script.
#
# Usage: new-task-worktree.sh <repo-name> <branch>
#   new-task-worktree.sh my-app feat/login
#   new-task-worktree.sh my-api fix/null-cart
# <repo-name> is the directory name of a repo below KIT_PROJECTS_DIR (see kit.conf).
# Env: WT_SKIP_DEPS=1 skip the dependency clone; WT_MIN_FREE_GB (default KIT_MIN_FREE_GB) free-space floor;
#      WT_OVERRIDE=1 ignore the floor once; WT_REPORT=1 print a space breakdown when refusing.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/kit-config.sh
. "$HERE/../lib/kit-config.sh" && kit_config_load
# shellcheck source=../lib/wt-roots.sh
. "$HERE/../lib/wt-roots.sh"
set -euo pipefail

REPO="${1:?repo dir name under $KIT_PROJECTS_DIR, e.g. my-app}"
BRANCH="${2:?branch name, e.g. feat/login or fix/foo}"
ROOT="$(kit_resolve_repo "$REPO" || true)"
[ -n "$ROOT" ] || { echo "ERROR: no git repo named '$REPO' below $KIT_PROJECTS_DIR (KIT_SCAN_DEPTH=$KIT_SCAN_DEPTH; edit kit.conf)"; exit 1; }

# Session awareness: warn when OTHER live Claude sessions are already working in this repo's tree - the collision
# class behind stray commits and stash conflicts. Advisory only, never blocks.
if [ -x "$HERE/sessions-live.sh" ]; then
  others=$(bash "$HERE/sessions-live.sh" 2>/dev/null | grep -F -e "/$REPO " -e "/$REPO/" -e "/${REPO}__" || true)
  [ -n "$others" ] && printf 'WARNING: other live session(s) in %s:\n%s\n' "$REPO" "$others"
fi
[ -d "$ROOT/.git" ] || { echo "ERROR: no git repo at $ROOT"; exit 1; }

# Disk guard: a full disk corrupts builds and degrades the machine. Refuse to add a worktree under the floor.
MIN_FREE_GB="${WT_MIN_FREE_GB:-$KIT_MIN_FREE_GB}"
WT_ROOT_DIR="$(wt_worktree_root)"
free_kb="$(wt_free_kb "$WT_ROOT_DIR")"
if [ "${WT_OVERRIDE:-0}" != "1" ] && [ "${free_kb:-0}" -lt $((MIN_FREE_GB*1024*1024)) ]; then
  printf 'REFUSING: %s GB free (< %s GB).\n' "$((${free_kb:-0}/1024/1024))" "$MIN_FREE_GB" >&2
  # No du scan by default: it can take minutes on a loaded disk, exactly when the disk is starved.
  if [ "${WT_REPORT:-0}" = "1" ]; then
    echo "Top space users:" >&2
    du -sk "$WT_ROOT_DIR" "$HOME/.cache" "$HOME/Library/Caches" 2>/dev/null | sort -rn | awk '{printf "  %6.1f GB  %s\n",$1/1048576,$2}' >&2
  else
    echo "  (space breakdown skipped: it is slow on a busy disk. WT_REPORT=1 $0 $*)" >&2
  fi
  echo "Cleanup: bash $HERE/workspace-hygiene.sh   (removes merged+clean trees; never one in use)" >&2
  echo "Override once: WT_OVERRIDE=1 $0 $*" >&2
  exit 3
fi

SLUG="$(printf '%s' "$BRANCH" | tr '/' '-')"
WT="$WT_ROOT_DIR/${REPO}__${SLUG}"
mkdir -p "$(dirname "$WT")"

git -C "$ROOT" fetch origin -q
# Detect the repo's actual default branch (main, master, ...); never hardcode it.
DEF="$(git -C "$ROOT" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##')"
[ -z "$DEF" ] && DEF="$(git -C "$ROOT" remote show origin 2>/dev/null | sed -n 's/.*HEAD branch: //p' | head -1)"
if [ -z "$DEF" ]; then for b in main master; do git -C "$ROOT" show-ref --verify --quiet "refs/remotes/origin/$b" && { DEF="$b"; break; }; done; fi
[ -z "$DEF" ] && DEF="main"
if grep -qx "worktree $WT" < <(git -C "$ROOT" worktree list --porcelain); then
  echo "already exists: $WT"; exit 0
fi
# Reuse the branch if it already exists (e.g. resuming), else create off fresh default.
if git -C "$ROOT" show-ref --verify --quiet "refs/heads/$BRANCH"; then
  git -C "$ROOT" worktree add "$WT" "$BRANCH"
else
  git -C "$ROOT" worktree add "$WT" -b "$BRANCH" "origin/$DEF"
  # Empty start commit: a brand-new branch sits at origin/$DEF, 0 commits ahead - indistinguishable from
  # "fully merged" by ancestry alone, so a post-merge sweep once deleted a fresh worktree and its uncommitted plan.
  # One commit ahead makes it unmistakably live. Conventional message so commitlint hooks accept it; never fatal.
  git -C "$WT" commit -q --allow-empty -m "chore: start $BRANCH" \
    || echo "WARN: could not make the empty start commit in $WT - make one by hand: git commit --allow-empty -m 'chore: start $BRANCH'" >&2
fi
# Deps via the shared APFS-clone cache (near-zero disk). Non-fatal; WT_SKIP_DEPS=1 to skip.
if [ "${WT_SKIP_DEPS:-0}" != "1" ] && [ -f "$WT/package.json" ] && [ -f "$HERE/wt-deps.sh" ]; then
  bash "$HERE/wt-deps.sh" "$WT" || echo "WARN: wt-deps failed - run: wt-deps.sh $WT" >&2
fi
echo "worktree: $WT"
echo "   branch:   $BRANCH (off origin/$DEF)"
echo "   work HERE; never touch $ROOT (it stays on main). When done: PR, then run worktree-cleanup.sh."
