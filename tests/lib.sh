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
export KIT_CONF=/nonexistent KIT_NOTIFY_CMD="" KIT_TRUSTED_ORGS="" KIT_MIN_FREE_GB=0 WT_MIN_FREE_GB=0   # a CI runner may have little free disk: the floor is not what these tests are about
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
# (the command goes in on stdin: as an argument Git Bash would rewrite a leading /path into a Windows path)
json_bash() { printf '%s' "$1" | python3 -I -c 'import json,sys; print(json.dumps({"tool_name":"Bash","tool_input":{"command":sys.stdin.read()},"cwd":sys.argv[1] if len(sys.argv)>1 else "/"}))' "${2:-/}"; }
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

# make_gh_stub <dir>: a fake `gh` first on PATH. Every call is appended to <dir>/calls.log. `gh <a> <b> ...` runs the
# executable <dir>/handlers/<a>-<b> (arguments after the first two) when it exists, else prints a note and exits 1.
# A handler named just <a> is the fallback for any `gh <a> ...`. Tests write handlers with `gh_handler <dir> <a-b> '<shell body>'`.
make_gh_stub() {
  mkdir -p "$1/bin" "$1/handlers"
  cat > "$1/bin/gh" <<STUB
#!/usr/bin/env bash
d="$1"
printf '%s\n' "\$*" >> "\$d/calls.log"
h="\$d/handlers/\${1:-x}-\${2:-x}"
if [ -x "\$h" ]; then shift 2; exec "\$h" "\$@"; fi
h="\$d/handlers/\${1:-x}"
if [ -x "\$h" ]; then shift; exec "\$h" "\$@"; fi
echo "gh stub: no handler for: \$*" >&2; exit 1
STUB
  chmod +x "$1/bin/gh"
  : > "$1/calls.log"
}
gh_handler() { printf '#!/usr/bin/env bash\n%s\n' "$3" > "$1/handlers/$2"; chmod +x "$1/handlers/$2"; }
# make_claude_stub <dir> <mode>: a fake `claude` CLI. modes: ok (prints $CLAUDE_STUB_OUT or a default JSON object),
# empty, crash, ratelimit, argv (prints its arguments, one per line)
make_claude_stub() {
  mkdir -p "$1"
  case "$2" in
    ok)        printf '#!/usr/bin/env bash\ncat >/dev/null 2>&1 </dev/null; printf "%%s\\n" "${CLAUDE_STUB_OUT:-{\\"name\\":\\"stub-rule\\",\\"summary\\":\\"s\\"}}"\n' > "$1/claude" ;;
    empty)     printf '#!/usr/bin/env bash\nexit 0\n' > "$1/claude" ;;
    crash)     printf '#!/usr/bin/env bash\necho "TypeError: boom" >&2\nexit 1\n' > "$1/claude" ;;
    ratelimit) printf '#!/usr/bin/env bash\necho "usage limit reached" >&2\nexit 1\n' > "$1/claude" ;;
    argv)      printf '#!/usr/bin/env bash\nfor a in "$@"; do printf "%%s\\n" "$a"; done\n' > "$1/claude" ;;
    *) return 1 ;;
  esac
  chmod +x "$1/claude"
}
# is_windows: Git Bash / MSYS / Cygwin
is_windows() { case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) return 0 ;; esac; return 1; }
# skip <reason>: record a skipped group (printed, not counted as pass or fail)
skip() { printf '  skip %s\n' "$1"; }
