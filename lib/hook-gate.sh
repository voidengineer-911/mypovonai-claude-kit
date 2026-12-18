# shellcheck shell=bash
# lib/hook-gate.sh - sourced FIRST by every hook: exits 0 (hook does nothing) when the hook is listed in
# KIT_DISABLED_HOOKS (comma or space separated, with or without the .sh suffix), e.g. in kit.conf:
#   KIT_DISABLED_HOOKS=block-stash-pop,block-pkill-pattern
# Exception: protect-config ignores the setting when it came from kit.conf (only the environment can disable it).
# Also loads the kit config and puts the shared python helpers on KIT_LIB.
_kg_here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=kit-config.sh
. "$_kg_here/kit-config.sh" && kit_config_load
KIT_LIB="$_kg_here"; export KIT_LIB PYTHONDONTWRITEBYTECODE=1
_kg_name="$(basename "${BASH_SOURCE[1]:-$0}" .sh)"
_kg_list=",$(printf '%s' "${KIT_DISABLED_HOOKS:-}" | tr ' ' ',' | sed 's/\.sh//g'),"
case "$_kg_list" in
  *",$_kg_name,"*)
    # protect-config guards the config itself: a disable list read from kit.conf must not be able to switch it off
    if [ "$_kg_name" = protect-config ] && [ "${KIT_DISABLED_FROM_FILE:-0}" = 1 ]; then :; else exit 0; fi ;;
esac
# One denial-log line whenever this hook exits 2 (deny). The reason is a fixed phrase per hook, never the command.
_kit_gate_name="$_kg_name"
_kit_on_exit() {
  local rc=$?
  if [ "$rc" -eq 2 ]; then
    local why
    case "$_kit_gate_name" in
      block-git-add-all) why="mass staging (add-all form)" ;;
      block-no-verify) why="git hook bypass (--no-verify / -n / hooksPath / skip env)" ;;
      block-destructive) why="destructive command (force push / reset --hard / clean -fdx / rm -rf root)" ;;
      block-pkill-pattern) why="kill by name, or lock around git push" ;;
      block-root-checkout-commit) why="commit on a root checkout (main/master)" ;;
      block-stash-pop) why="shared-stash command (pop / bare stash / clear)" ;;
      block-worktree-install) why="per-worktree install while a clone cache exists" ;;
      block-handoff-clobber) why="write to another session's handoff file" ;;
      protect-config) why="write to a gate config or a kit/settings file" ;;
      *) why="denied" ;;
    esac
    kit_denylog "$_kit_gate_name" "$why"
  fi
  return "$rc"
}
trap _kit_on_exit EXIT
unset _kg_here _kg_name _kg_list
