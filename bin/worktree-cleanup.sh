#!/usr/bin/env bash
# Tidy worktrees + merged branches across EVERY repo that has them. SAFE: never removes a worktree with
# uncommitted changes, never removes a recently-touched worktree, never deletes an unmerged branch.
#
#   worktree-cleanup.sh [--dry-run]
#     --dry-run   print what would be removed/deleted/changed and change nothing (no prune, no checkout, no pull,
#                 no worktree removal, no branch deletion; remote-tracking refs are still fetched)
#   KIT_PARK_ROOTS=1   opt in: also park each ROOT checkout on its default branch (checkout + fast-forward pull).
#                      Off by default: it changes a checkout you did not name.
#
# Design notes (each from a measured defect):
#   1. The repo set is DISCOVERED (every git repo below KIT_PROJECTS_DIR, plus every repo named by an existing worktree
#      directory), never a hard-coded list: a cleanup tool that names the things it cleans silently stops covering
#      anything added afterwards.
#   2. The default branch is read per repo from origin/HEAD (main, master, ...), never assumed.
#   3. Merged + clean + untouched-for-2h worktrees are removed, so they do not pile up.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../lib/kit-config.sh
. "$HERE/../lib/kit-config.sh" && kit_config_load
set -uo pipefail
# shellcheck source=../lib/wt-safety.sh
. "$HERE/../lib/wt-safety.sh" 2>/dev/null || { echo "worktree-cleanup: lib/wt-safety.sh missing; refusing to reap without the safety checks" >&2; exit 2; }
# shellcheck source=../lib/wt-roots.sh
. "$HERE/../lib/wt-roots.sh"

# shellcheck source=../lib/args.sh
. "$HERE/../lib/args.sh" || exit 2
args_help "${BASH_SOURCE[0]}" "$@"
DRY="${DRY_RUN:-0}"
for _a in "$@"; do
  case "$_a" in
    --dry-run) DRY=1 ;;
    *) args_unknown "${BASH_SOURCE[0]}" "$_a" ;;
  esac
done
say() { if [ "$DRY" = 1 ]; then echo "  would $*"; else echo "  $*"; fi; }

PROJECTS="$KIT_PROJECTS_DIR"
WT_DIRS="$(wt_all_roots)"
# A worktree touched more recently than this is assumed to belong to a live
# session and is left alone even when its branch has merged.
FRESH_MIN="${WORKTREE_FRESH_MIN:-120}"

# --- discover every repo root, rather than naming them ----------------------
# (a) every repo below KIT_PROJECTS_DIR (kit_list_repo_roots)
# (b) repos named by an existing worktree dir: <repo>__<branch>
discover_roots() {
  { kit_list_repo_roots
    while IFS= read -r _wd; do
      [ -n "$_wd" ] || continue
      for w in "$_wd"/*/; do
        [ -d "$w" ] || continue
        r="${w%/}"; r="${r##*/}"; r="${r%%__*}"
        kit_resolve_repo "$r" 2>/dev/null || true
      done
    done <<EOR
$WT_DIRS
EOR
  } | sort -u
}

default_branch() {  # origin/HEAD, else main, else master
  local root="$1" b
  b="$(git -C "$root" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)"
  b="${b#origin/}"
  if [ -z "$b" ]; then
    git -C "$root" show-ref -q --verify refs/remotes/origin/main && b=main
  fi
  if [ -z "$b" ]; then
    git -C "$root" show-ref -q --verify refs/remotes/origin/master && b=master
  fi
  printf '%s' "${b:-main}"
}

roots=(); while IFS= read -r r; do [ -n "$r" ] && roots+=("$r"); done < <(discover_roots)
# Positive control: an empty discovery means the layout moved (or the directory is unreadable) -
# report it instead of exiting 0 with "done." and cleaning nothing.
if [ "${#roots[@]}" -eq 0 ]; then
  echo "worktree-cleanup: discovered ZERO repos under $PROJECTS — nothing scanned (layout moved, or no access; check KIT_PROJECTS_DIR in kit.conf)" >&2
  exit 1
fi

n_repos=0; n_wt_removed=0; n_br_deleted=0; n_wt_live=0
# `${roots[@]+"${roots[@]}"}`, not a bare `"${roots[@]}"`: under `set -u` bash 3.2 (the macOS /bin/bash)
# treats an empty array's expansion as an unbound variable and aborts.
for ROOT in ${roots[@]+"${roots[@]}"}; do
  r="${ROOT##*/}"
  n_repos=$((n_repos + 1))
  DEF="$(default_branch "$ROOT")"
  echo "=== $r (default: $DEF) ==="
  [ "$DRY" = 1 ] || git -C "$ROOT" worktree prune   # drop dead worktree refs (dir gone)
  _ut "${KIT_UT_FAST:-30}" git -C "$ROOT" fetch origin "$DEF" -q || true

  # Park the ROOT checkout on its default branch (opt in: KIT_PARK_ROOTS=1; keeps untracked files).
  if [ "${KIT_PARK_ROOTS:-0}" = 1 ]; then
    cur="$(git -C "$ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null)"
    if [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]; then
      echo "  root on '$cur' has TRACKED local changes - left as-is (commit first)"
    elif [ "$DRY" = 1 ]; then
      if [ "$cur" != "$DEF" ]; then say "move root: $cur -> $DEF"; else say "fast-forward root $DEF"; fi
    elif [ "$cur" != "$DEF" ]; then
      git -C "$ROOT" checkout -q "$DEF" && git -C "$ROOT" pull --ff-only -q origin "$DEF" 2>/dev/null && echo "  root: $cur -> $DEF"
    else
      git -C "$ROOT" pull --ff-only -q origin "$DEF" 2>/dev/null && echo "  root: $DEF freshened"
    fi
  fi

  # merged <branch>: in origin/<default> as an ancestor, OR (squash/rebase merges,
  # which rewrite history) a MERGED PR on GitHub whose head is this branch's exact
  # tip. The tip match is the safety: a branch that gained commits after its PR
  # merged is NOT merged, so unpushed work is never removed. No gh -> ancestor only.
  merged() {
    # A branch is merged when ALL its commits are in origin/<default> AND it has commits of its own (reflog). 0 commits
    # ahead with no commit of its own is a NEW branch (git worktree add -b x origin/main), not a merged one: that once reaped
    # a brand-new worktree and its uncommitted plan. Otherwise a MERGED PR at this exact tip.
    git -C "$ROOT" merge-base --is-ancestor "$1" "origin/$DEF" 2>/dev/null && branch_has_own_commits "$ROOT" "$1" && return 0
    command -v "${HYGIENE_GH:-gh}" >/dev/null 2>&1 || return 1
    local tip heads
    tip="$(git -C "$ROOT" rev-parse "$1" 2>/dev/null)" || return 1
    heads="$(cd "$ROOT" && _ut "${KIT_UT_FAST:-30}" "${HYGIENE_GH:-gh}" pr list --head "$1" --state merged --json headRefOid --jq '.[].headRefOid' 2>/dev/null)" || return 1
    grep -qxF "$tip" < <(printf '%s\n' "$heads") && return 0
    # squash merge whose PR head moved after merge - content-identical to main counts as merged
    local slug; slug="$(git -C "$ROOT" remote get-url origin 2>/dev/null | sed -E 's#.*github.com[:/]##; s#\.git$##')"
    wt_squash_integrated "$ROOT" "$slug" "$1" "origin/$DEF" "$1"
  }

  # A LOCAL BRANCH (no worktree, no files) that is an ancestor of origin/<default> loses nothing when deleted, so
  # branch deletion keeps the ancestor rule; only WORKTREE removal needs the strict merged() above.
  branch_merged() {
    git -C "$ROOT" merge-base --is-ancestor "$1" "origin/$DEF" 2>/dev/null && return 0
    merged "$1"
  }

  # Remove worktrees whose branch is already merged AND that hold no work.
  # Three gates, all required: merged (ancestor, or squash-merged PR at this tip), no uncommitted
  # changes (tracked or untracked), and not touched in the last FRESH_MIN
  # minutes — a fresh worktree belongs to a session that is still using it.
  while IFS= read -r wt; do
    [ -n "$wt" ] || continue
    [ "$wt" = "$ROOT" ] && continue
    wb="$(git -C "$wt" rev-parse --abbrev-ref HEAD 2>/dev/null)"
    [ -z "$wb" ] || [ "$wb" = HEAD ] && continue
    case "$wb" in "$DEF"|main|master|preview) continue;; esac
    merged "$wb" || continue
    if [ "$(wt_dirty_count "$wt")" != "0" ]; then
      echo "  kept (uncommitted changes): $wb"; continue
    fi
    if [ -n "$(find "$wt" -maxdepth 0 -mmin "-$FRESH_MIN" 2>/dev/null)" ]; then
      echo "  kept (touched < ${FRESH_MIN}m ago): $wb"; continue
    fi
    if [ "$DRY" = 1 ]; then
      say "remove merged worktree: $wb ($wt)"; n_wt_removed=$((n_wt_removed + 1))
    elif git -C "$ROOT" worktree remove "$wt" 2>/dev/null; then
      echo "  removed merged worktree: $wb"; n_wt_removed=$((n_wt_removed + 1))
    fi
  done < <(git -C "$ROOT" worktree list --porcelain | awk '/^worktree /{sub(/^worktree /,""); print}')
  [ "$DRY" = 1 ] || git -C "$ROOT" worktree prune

  # Delete LOCAL branches already merged into origin/<default> (skip the default
  # branch + preview + any branch still checked out in a worktree).
  active="$(git -C "$ROOT" worktree list --porcelain | awk '/^branch /{gsub("refs/heads/","",$2);print $2}')"
  while IFS= read -r b; do
    [ -z "$b" ] && continue
    case "$b" in "$DEF"|main|master|preview) continue;; esac
    grep -qxF "$b" < <(printf '%s\n' "$active") && continue
    if branch_merged "$b"; then
      if [ "$DRY" = 1 ]; then say "delete merged branch: $b"; n_br_deleted=$((n_br_deleted + 1))
      else git -C "$ROOT" branch -D "$b" >/dev/null 2>&1 && { echo "  deleted merged branch: $b"; n_br_deleted=$((n_br_deleted + 1)); }
      fi
    fi
  done < <(git -C "$ROOT" branch --format='%(refname:short)')

  live="$(git -C "$ROOT" worktree list | grep -c .)"
  n_wt_live=$((n_wt_live + live))
  echo "  live worktrees: $live"
done
if [ "$DRY" = 1 ]; then verb_wt="would remove"; verb_br="would delete"; else verb_wt="removed"; verb_br="deleted"; fi
echo "done$([ "$DRY" = 1 ] && echo ' (DRY RUN, nothing changed)'). scanned=$n_repos repos · worktrees $verb_wt=$n_wt_removed · branches $verb_br=$n_br_deleted · worktrees live=$n_wt_live"
