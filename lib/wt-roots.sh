# shellcheck shell=bash
# lib/wt-roots.sh - where task worktrees and the wt-deps dependency cache live.
#
#   wt_worktree_root   $KIT_WORKTREE_DIR
#   wt_cache_root      $KIT_DEPS_CACHE
#   wt_all_roots       the worktree root when it exists (one per line); listers/cleaners iterate this
#   wt_free_kb <path>  free KB of the volume <path> is (or WOULD be) on: df of its nearest existing ancestor
#
# Cache and worktrees must share an APFS volume for clones; wt-deps.sh falls back to a plain install when they do not.
# bash 3.2 safe.

command -v kit_config_load >/dev/null 2>&1 || . "$(dirname "${BASH_SOURCE[0]}")/kit-config.sh"
[ -n "${KIT_HOME:-}" ] || kit_config_load

wt_worktree_root() { printf '%s' "${KIT_WORKTREE_DIR:?wt-roots: kit config not loaded}"; }
wt_cache_root() { printf '%s' "${KIT_DEPS_CACHE:?wt-roots: kit config not loaded}"; }
wt_all_roots() {
  local r; r="$(wt_worktree_root)"
  [ -d "$r" ] && printf '%s\n' "$r"
  return 0
}
wt_free_kb() {
  local p="${1:-$HOME}"
  while [ ! -d "$p" ] && [ "$p" != "/" ] && [ -n "$p" ]; do p="$(dirname "$p")"; done
  df -k "$p" 2>/dev/null | awk 'NR==2{print $4}'
}
