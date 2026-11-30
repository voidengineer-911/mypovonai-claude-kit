# shellcheck shell=bash
# tests/lib.sh - tiny assertion helpers. Plain bash (3.2 safe), no dependencies.
# Every test file sources this, gets an isolated HOME and git identity, and ends with `finish`.

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR   # a harness may export these; tests must not inherit them
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/kit-test.XXXXXX")" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME"
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
: > "$GIT_CONFIG_GLOBAL"
git config --global init.defaultBranch main
git config --global protocol.file.allow always
export KIT_PROJECTS_DIR="$T/projects" KIT_WORKTREE_DIR="$T/projects/_worktrees" KIT_STATE_DIR="$T/state" KIT_DEPS_CACHE="$T/cache"
export KIT_CONF=/nonexistent KIT_NOTIFY_CMD="" KIT_TRUSTED_ORGS=""
mkdir -p "$KIT_PROJECTS_DIR" "$KIT_STATE_DIR"

PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); printf '  ok   %s\n' "$1"; }
bad()  { FAIL=$((FAIL+1)); printf '  FAIL %s\n' "$1"; }
# assert_eq <expected> <actual> <description>
assert_eq() { if [ "$1" = "$2" ]; then ok "$3"; else bad "$3 (expected '$1', got '$2')"; fi; }
# assert_exit <expected-code> <description> <cmd...>   (stdin is passed through)
assert_exit() {
  local want="$1" desc="$2"; shift 2
  local got=0; "$@" >/dev/null 2>&1 || got=$?
  assert_eq "$want" "$got" "$desc"
}
assert_file()    { if [ -e "$1" ]; then ok "$2"; else bad "$2 (missing $1)"; fi; }
assert_no_file() { if [ ! -e "$1" ]; then ok "$2"; else bad "$2 (still exists: $1)"; fi; }
assert_contains() { case "$1" in *"$2"*) ok "$3" ;; *) bad "$3 (no '$2' in '$1')" ;; esac; }
finish() { printf '%s: %d passed, %d failed\n' "$(basename "$0")" "$PASS" "$FAIL"; [ "$FAIL" -eq 0 ]; }

# json_bash <command> [cwd]  -> a PreToolUse/PostToolUse payload for the Bash tool
json_bash() { python3 -I -c 'import json,sys; print(json.dumps({"tool_name":"Bash","tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2] if len(sys.argv)>2 else "/"}))' "$@"; }
# json_write <tool> <path> [session_id] [agent_type]
json_write() { python3 -I -c 'import json,sys; d={"tool_name":sys.argv[1],"tool_input":{"file_path":sys.argv[2]},"session_id":sys.argv[3] if len(sys.argv)>3 else ""}
if len(sys.argv)>4 and sys.argv[4]: d["agent_type"]=sys.argv[4]
print(json.dumps(d))' "$@"; }
# run_hook <hook-name> <payload>  -> exit code of the hook
run_hook() { local h="$1" p="$2" rc=0; printf '%s' "$p" | bash "$ROOT/hooks/$h.sh" >/dev/null 2>&1 || rc=$?; echo "$rc"; }

# make_repo <name>: a bare "origin" plus a clone in $KIT_PROJECTS_DIR/<name> with one commit on main; prints the clone path
make_repo() {
  local bare="$T/origin/$1.git" clone="$KIT_PROJECTS_DIR/$1"
  mkdir -p "$T/origin"; git init -q --bare "$bare"
  git clone -q "$bare" "$clone" 2>/dev/null
  git -C "$clone" checkout -q -b main 2>/dev/null || true
  echo hi > "$clone/README.md"; git -C "$clone" add README.md; git -C "$clone" commit -q -m init
  git -C "$clone" push -q -u origin main 2>/dev/null
  git -C "$bare" symbolic-ref HEAD refs/heads/main
  git -C "$clone" remote set-head origin main >/dev/null 2>&1
  printf '%s' "$clone"
}
