# shellcheck shell=bash
# lib/handoff.sh - where a session's handoff lives, and the menu of OTHER sessions' handoffs.
#
# A handoff is a small file with five sections (Goal, Current state, Done, In progress, Left to do) that makes a /clear
# or a fresh session lossless. It is PER SESSION: <repo>/.handoff/<session-id>.md, or ~/.claude/handoff/<session-id>.md
# outside a repo. A single shared path per project let two parallel sessions destroy each other's state (the second
# write silently wiped the first). The kit never writes handoff CONTENT (the model does, with Write/Edit), so the only
# fix that holds is that two sessions never resolve to the same path.
#
#   handoff_session_id [id]   a filesystem-safe id, never empty
#   handoff_dir <repo-root>   the directory holding the session handoffs
#   handoff_goal <file>       first non-comment line of the "## Goal" section ("" for a never-filled template)
#   handoff_menu <dir> <own> [max]   lines "path<TAB>YYYY-MM-DD HH:MM<TAB>goal", newest first, never own, never blank templates

handoff_session_id() {
  local sid="${1:-${CLAUDE_CODE_SESSION_ID:-${CLAUDE_SESSION_ID:-}}}" safe
  [ -n "$sid" ] || sid="pid-${PPID:-$$}"
  # "." is NOT allowed: keeping it would let "a/../../b" carry ".." into a file name
  safe="$(printf '%s' "$sid" | tr -c 'A-Za-z0-9_-' '-' | cut -c1-64)"
  printf '%s' "$safe" | grep -q '[A-Za-z0-9_]' || safe="session"
  printf '%s' "$safe"
}

handoff_dir() {
  local root="${1-}"
  if [ -n "$root" ]; then printf '%s/.handoff' "$root"; else printf '%s/.claude/handoff' "$HOME"; fi
}

handoff_goal() {
  awk '/^## Goal/{g=1;next} /^## /{g=0} g && !/^<!--/ && NF {print; exit}' "${1-}" 2>/dev/null | cut -c1-140
}

handoff_menu() {
  local dir="${1-}" own="${2-}" max="${3:-8}" f mt goal
  case "$max" in ''|*[!0-9]*) max=8 ;; esac
  for f in "$dir"/*.md; do
    [ -f "$f" ] || continue
    [ "$f" = "$own" ] && continue
    goal="$(handoff_goal "$f")"
    [ -n "$goal" ] || continue
    # GNU first: on Linux `stat -f` is a filesystem report that does NOT fail, so a BSD-first chain prints garbage there
    mt="$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f" 2>/dev/null || echo 0)"
    case "$mt" in ''|*[!0-9]*) mt=0 ;; esac
    printf '%s\t%s\t%s\n' "$mt" "$f" "$goal"
  done | sort -rn | head -n "$max" | while IFS="$(printf '\t')" read -r mt f goal; do
    printf '%s\t%s\t%s\n' "$f" "$(date -r "$mt" '+%Y-%m-%d %H:%M' 2>/dev/null || date -d "@$mt" '+%Y-%m-%d %H:%M' 2>/dev/null)" "$goal"
  done
}
