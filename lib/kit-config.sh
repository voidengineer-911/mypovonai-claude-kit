# shellcheck shell=bash
# lib/kit-config.sh - the ONE loader for kit configuration, plus the helpers every tool shares.
#
#   . "$KIT_LIB/kit-config.sh" && kit_config_load
#
# kit_config_load PARSES kit.conf (never sources it; first hit of: $KIT_CONF, ~/.claude/kit/kit.conf, <kit home>/kit.conf),
# then fills every key still unset with the built-in default, and exports them. bash 3.2 safe.
#
#   kit_notify <title> <body>   pluggable alert: runs $KIT_NOTIFY_CMD, or prints to stdout when it is empty
#   kit_list_repo_roots         every git repo root below $KIT_PROJECTS_DIR, one per line
#   kit_resolve_repo <name>     the repo root whose directory name is <name> (exit 1 when none)
#   kit_trusted_repo <dir>      0 when <dir> has a github.com origin owned by $KIT_TRUSTED_ORGS and lives under
#                               $KIT_PROJECTS_DIR or $KIT_WORKTREE_DIR
#   kit_owner_trusted <owner>   0 when <owner> is listed in $KIT_TRUSTED_ORGS (case-insensitive)
#   _ut <secs> <cmd...>         run a command under a hard wall clock (124 on timeout)

KIT_VERSION="0.2.0"; export KIT_VERSION

# Git Bash on Windows. Two differences would otherwise break every `python3 ... | read` pipeline in the kit:
#   - `python3` is often missing, or only a Microsoft Store stub that prints a prompt and exits 9009
#   - native Windows Python writes text with CRLF line endings, which bash reads as part of the value ("-\r" is not "-")
# So `python3` becomes a function (exported to child bash processes) that runs the first interpreter that works
# (python3, python, py), drops every CR from its stdout and keeps its exit status. KIT_BASH is the bash running us, for
# a Python child that must start `bash` (the `bash` on PATH can be the WSL launcher).
case "${OSTYPE:-}" in
  msys*|cygwin*|win32*)
    KIT_BASH="${KIT_BASH:-$BASH}"; export KIT_BASH
    for _kp in python3 python py; do
      if command -v "$_kp" >/dev/null 2>&1 && "$_kp" -c 'import sys' >/dev/null 2>&1; then
        KIT_PYTHON="$_kp"; export KIT_PYTHON
        python3() { local _o _rc; _o="$(command "$KIT_PYTHON" "$@"; printf 'x%s' "$?")"; _rc="${_o##*x}"; _o="${_o%x*}"; printf '%s' "${_o//$'\r'/}"; return "$_rc"; }
        export -f python3
        break
      fi
    done
    unset _kp ;;
esac

# kit_conf_parse <file>: STRICT, non-executing reader for kit.conf. The file is data, never shell code: it is not
# sourced, nothing in it is expanded or run. Accepted lines are `KEY=value` where KEY is one of KIT_CONF_KEYS;
# the value is taken literally (one pair of surrounding quotes is removed; a leading `~/` becomes $HOME/).
# Blank lines and `#` comments are skipped; anything else is ignored with a warning on stderr.
# An already-set environment variable wins over the file. Keys assigned from the file are recorded in KIT_CONF_SET.
KIT_CONF_KEYS=" KIT_PROJECTS_DIR KIT_WORKTREE_DIR KIT_SCAN_DEPTH KIT_TRUSTED_ORGS KIT_DEPS_CACHE KIT_STATE_DIR KIT_MIN_FREE_GB KIT_DISABLED_HOOKS KIT_PARK_ROOTS KIT_NOTIFY_CMD KIT_MEMORY_DIR KIT_MEMORY_INJECT KIT_RESTORE_DRILL_CMD "
kit_conf_parse() {
  local f="$1" line key val n=0 q
  KIT_CONF_SET=""
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n+1))
    line="${line#"${line%%[![:space:]]*}"}"; line="${line%"${line##*[![:space:]]}"}"
    case "$line" in ''|'#'*) continue ;; esac
    if [[ "$line" =~ ^([A-Z_][A-Z0-9_]*)=(.*)$ ]]; then
      key="${BASH_REMATCH[1]}"; val="${BASH_REMATCH[2]}"
    else
      echo "kit.conf:$n: ignored (not a KEY=value line)" >&2; continue
    fi
    case "$KIT_CONF_KEYS" in *" $key "*) ;; *) echo "kit.conf:$n: ignored unknown key $key" >&2; continue ;; esac
    val="${val#"${val%%[![:space:]]*}"}"
    if [ "${#val}" -ge 2 ]; then
      q="${val:0:1}"
      case "$q" in "'"|'"')
        if [ "${val: -1}" = "$q" ]; then
          q="${val:1:${#val}-2}"                       # strip only a single clean pair: no same quote inside
          case "$q" in *"${val:0:1}"*) ;; *) val="$q" ;; esac
        fi ;;
      esac
    fi
    # shellcheck disable=SC2088  # a LITERAL tilde in the file is what we match
    case "$val" in "~") val="$HOME" ;; "~/"*) val="$HOME/${val#\~/}" ;; esac
    [ -z "${!key+x}" ] || continue                      # the environment wins
    printf -v "$key" '%s' "$val"
    KIT_CONF_SET="$KIT_CONF_SET $key"
  done < "$f"
}

kit_config_load() {
  local _here _cand _f=""
  _here="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd)"
  KIT_HOME="${KIT_HOME:-$(cd "$_here/.." 2>/dev/null && pwd)}"
  # your own file wins over the one shipped next to the scripts (as a plugin, that copy sits in a cache that updates replace)
  for _cand in "${KIT_CONF:-}" "$HOME/.claude/kit/kit.conf" "$KIT_HOME/kit.conf"; do
    if [ -n "$_cand" ] && [ -f "$_cand" ]; then _f="$_cand"; break; fi
  done
  KIT_CONF_SET=""
  [ -n "$_f" ] && kit_conf_parse "$_f"
  # a disabled-hooks list that came from the FILE is flagged: protect-config ignores it (only the environment can switch it off)
  KIT_DISABLED_FROM_FILE=0
  case "$KIT_CONF_SET" in *" KIT_DISABLED_HOOKS"*) KIT_DISABLED_FROM_FILE=1 ;; esac
  : "${KIT_PROJECTS_DIR:=$HOME/projects}"
  : "${KIT_WORKTREE_DIR:=$KIT_PROJECTS_DIR/_worktrees}"
  : "${KIT_SCAN_DEPTH:=4}"
  : "${KIT_TRUSTED_ORGS:=}"
  : "${KIT_DEPS_CACHE:=$HOME/.cache/wt-deps}"
  : "${KIT_STATE_DIR:=$HOME/.claude/kit/state}"
  : "${KIT_MIN_FREE_GB:=30}"
  : "${KIT_NOTIFY_CMD:=}"
  : "${KIT_DISABLED_HOOKS:=}"
  : "${KIT_PARK_ROOTS:=0}"
  : "${KIT_MEMORY_DIR:=$HOME/.claude/memory}"
  : "${KIT_MEMORY_INJECT:=0}"
  : "${KIT_RESTORE_DRILL_CMD:=}"
  export KIT_DISABLED_HOOKS KIT_PARK_ROOTS KIT_DISABLED_FROM_FILE
  export KIT_MEMORY_DIR KIT_MEMORY_INJECT KIT_RESTORE_DRILL_CMD KIT_HOME KIT_PROJECTS_DIR KIT_WORKTREE_DIR KIT_SCAN_DEPTH KIT_TRUSTED_ORGS KIT_DEPS_CACHE KIT_STATE_DIR KIT_MIN_FREE_GB KIT_NOTIFY_CMD
  return 0
}

kit_notify() {
  local title="${1:-kit}" body="${2:-}"
  if [ -z "${KIT_NOTIFY_CMD:-}" ]; then
    printf '[%s] %s\n' "$title" "$body"
    return 0
  fi
  KIT_NOTIFY_TITLE="$title" KIT_NOTIFY_BODY="$body" sh -c "$KIT_NOTIFY_CMD" kit-notify "$title" "$body" >/dev/null 2>&1 \
    || echo "kit-notify: KIT_NOTIFY_CMD failed (alert not delivered): $title" >&2
  return 0
}

# Every directory below KIT_PROJECTS_DIR that is a git repo ROOT (a .git DIRECTORY, so linked worktrees, whose .git is
# a file, are not listed), never descending into a repo, node_modules or the worktree directory.
kit_list_repo_roots() {
  local base="${KIT_PROJECTS_DIR:?kit_list_repo_roots: kit_config_load first}" d
  [ -d "$base" ] || return 0
  while IFS= read -r d; do
    d="${d%/.git}"
    case "$d/" in "${KIT_WORKTREE_DIR%/}/"*) continue ;; esac
    printf '%s\n' "$d"
  done < <(find "$base" -maxdepth "$(( ${KIT_SCAN_DEPTH:-4} + 1 ))" \
             \( -name node_modules -o -name _worktrees \) -prune -o \
             -type d -name .git -print 2>/dev/null | sort)
}

kit_resolve_repo() {
  local name="${1:?kit_resolve_repo <name>}" r
  while IFS= read -r r; do
    [ "${r##*/}" = "$name" ] && { printf '%s\n' "$r"; return 0; }
  done < <(kit_list_repo_roots)
  return 1
}

# kit_trusted_repo <dir>: the gate for AUTOMATIC actions (hooks). The origin must be an exact github.com URL whose owner
# is listed in KIT_TRUSTED_ORGS (case-insensitive) AND the real path must sit under the projects or worktree directory.
kit_owner_trusted() {
  local owner="${1:-}" o
  [ -n "$owner" ] && [ -n "${KIT_TRUSTED_ORGS:-}" ] || return 1
  for o in $KIT_TRUSTED_ORGS; do
    [ "$(printf '%s' "$o" | tr '[:upper:]' '[:lower:]')" = "$(printf '%s' "$owner" | tr '[:upper:]' '[:lower:]')" ] && return 0
  done
  return 1
}

kit_trusted_repo() {
  local dir="${1:?kit_trusted_repo <dir>}" url owner real root
  [ -n "${KIT_TRUSTED_ORGS:-}" ] || return 1
  url="$(git -C "$dir" config --get remote.origin.url 2>/dev/null)" || return 1
  owner="$(printf '%s' "$url" | sed -nE 's#^(https://github\.com/|git@github\.com:|ssh://git@github\.com/)([A-Za-z0-9][A-Za-z0-9-]*)/[A-Za-z0-9._-]+(\.git)?/?$#\2#p')"
  [ -n "$owner" ] || return 1
  kit_owner_trusted "$owner" || return 1
  real="$(cd "$dir" 2>/dev/null && pwd -P)" || return 1
  for root in "$KIT_PROJECTS_DIR" "$KIT_WORKTREE_DIR"; do
    root="$(cd "$root" 2>/dev/null && pwd -P)" || continue
    case "$real/" in "$root"/*) return 0 ;; esac
  done
  return 1
}

# kit_denylog <hook> <reason>: append ONE line to $KIT_STATE_DIR/denials.log: ISO time, hook, short reason, cwd basename.
# Never the command text or its arguments (they can hold secrets). Tab separated; trimmed to the last 2000 lines at 1 MB.
kit_denylog() {
  local dir="${KIT_STATE_DIR:-$HOME/.claude/kit/state}" f base
  mkdir -p "$dir" 2>/dev/null || return 0
  f="$dir/denials.log"
  base="$(basename "${CLAUDE_PROJECT_DIR:-$PWD}" | tr -d '\t\r\n')"
  printf '%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${1:-hook}" "${2:-denied}" "${base:-?}" >> "$f" 2>/dev/null || return 0
  if [ "$(wc -c < "$f" 2>/dev/null | tr -d ' ')" -gt 1048576 ] 2>/dev/null; then
    tail -n 2000 "$f" > "$f.tmp" 2>/dev/null && mv -f "$f.tmp" "$f" 2>/dev/null
  fi
  return 0
}

# kit_date_ago <days>: ISO UTC timestamp <days> ago (BSD and GNU date).
kit_date_ago() {
  date -u -v-"${1:-7}"d +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "${1:-7} days ago" +%Y-%m-%dT%H:%M:%SZ
}

# kit_sha256: sha-256 of stdin (shasum on macOS, sha256sum on most Linux).
kit_sha256() {
  if command -v shasum >/dev/null 2>&1; then shasum -a 256; else sha256sum; fi | cut -d' ' -f1
}

# ── wall clock ────────────────────────────────────────────────────────────────
# _ut <seconds> <cmd...>: a network call (gh, git fetch) must never hang a sweep forever.
# One portable supervisor (macOS has no `timeout`): stdin is passed on explicitly (`<&0`) and the whole descendant tree is
# snapshotted BEFORE killing, because after the parent dies its children reparent and are lost.
if ! declare -F _ut_tree >/dev/null 2>&1; then
_ut_tree() {
  local c
  for c in $(pgrep -P "$1" 2>/dev/null); do _ut_tree "$c"; echo "$c"; done
}
fi
if ! declare -F _ut >/dev/null 2>&1; then
_ut() {
  local secs="$1"; shift
  "$@" <&0 & local p=$! t=0 k
  while kill -0 "$p" 2>/dev/null; do
    if [ "$t" -ge $((secs * 5)) ]; then
      k="$(_ut_tree "$p") $p"
      # shellcheck disable=SC2086  # $k is a pid list, split on purpose
      { kill -TERM $k; sleep 2; kill -KILL $k; } 2>/dev/null
      return 124
    fi
    sleep 0.2; t=$((t+1))
  done
  wait "$p"
}
fi
: "${KIT_UT_FAST:=30}"
