#!/usr/bin/env bash
# kit-config, new-task-worktree.sh and wt-deps.sh end to end in a sandbox.
. "$(dirname "$0")/lib.sh"
export KIT_HOME="$ROOT"
# shellcheck source=../lib/kit-config.sh
. "$ROOT/lib/kit-config.sh"; kit_config_load

echo "kit-config"
assert_eq "[t] hello" "$(kit_notify t hello)" "default alert goes to stdout"
export KIT_NOTIFY_CMD='printf "%s|%s|%s" "$1" "$2" "$KIT_NOTIFY_TITLE" > "'"$T"'/notified"'
kit_notify "T1" "body text"
assert_eq "T1|body text|T1" "$(cat "$T/notified")" "KIT_NOTIFY_CMD receives title as \$1, body as \$2"
export KIT_NOTIFY_CMD='exit 3'
assert_exit 0 "a failing KIT_NOTIFY_CMD never fails the caller" kit_notify x y
export KIT_NOTIFY_CMD=""

repo="$(make_repo cfgrepo)"
assert_eq "$repo" "$(kit_resolve_repo cfgrepo)" "kit_resolve_repo finds a repo below KIT_PROJECTS_DIR"
assert_exit 1 "kit_resolve_repo fails for an unknown repo" kit_resolve_repo nope
assert_contains "$(kit_list_repo_roots)" "cfgrepo" "kit_list_repo_roots lists it"
git -C "$repo" remote set-url origin https://github.com/acme/cfgrepo.git
assert_exit 1 "untrusted by default (KIT_TRUSTED_ORGS empty)" kit_trusted_repo "$repo"
export KIT_TRUSTED_ORGS="acme other"
assert_exit 0 "trusted when the origin owner is listed" kit_trusted_repo "$repo"
git -C "$repo" remote set-url origin git@github.com:ACME/cfgrepo.git
assert_exit 0 "owner match is case-insensitive, ssh form" kit_trusted_repo "$repo"
git -C "$repo" remote set-url origin https://github.com/evil/cfgrepo.git
assert_exit 1 "an unlisted owner is not trusted" kit_trusted_repo "$repo"
git -C "$repo" remote set-url origin https://evil.example/github.com/acme/cfgrepo.git
assert_exit 1 "a look-alike host is not trusted" kit_trusted_repo "$repo"
export KIT_TRUSTED_ORGS=""

echo "new-task-worktree.sh"
repo="$(make_repo taskrepo)"
out="$(bash "$ROOT/bin/new-task-worktree.sh" taskrepo feat/login 2>&1)"; rc=$?
assert_eq 0 "$rc" "creates a worktree"
wt="$KIT_WORKTREE_DIR/taskrepo__feat-login"
assert_file "$wt/.git" "worktree exists at <repo>__<branch-slug>"
assert_eq "feat/login" "$(git -C "$wt" rev-parse --abbrev-ref HEAD)" "on the requested branch"
assert_eq "chore: start feat/login" "$(git -C "$wt" log -1 --format=%s)" "branch starts with an empty commit (never looks 'merged')"
assert_eq "main" "$(git -C "$repo" rev-parse --abbrev-ref HEAD)" "root checkout untouched, still on main"
assert_contains "$out" "worktree:" "prints where it is"
assert_contains "$(bash "$ROOT/bin/new-task-worktree.sh" taskrepo feat/login 2>&1)" "already exists" "second call is idempotent"
assert_exit 1 "unknown repo name fails" bash "$ROOT/bin/new-task-worktree.sh" no-such-repo feat/x
assert_exit 3 "refuses below the free-space floor" env WT_MIN_FREE_GB=99999999 bash "$ROOT/bin/new-task-worktree.sh" taskrepo feat/floor
assert_no_file "$KIT_WORKTREE_DIR/taskrepo__feat-floor" "no worktree created when refusing"

echo "wt-deps.sh (APFS clone cache; npm is a shim)"
mkdir -p "$T/shim"
cat > "$T/shim/npm" <<'SH'
#!/bin/sh
echo "$PWD" >> "$KIT_TEST_NPM_LOG"
mkdir -p node_modules/dep && echo "module.exports=1" > node_modules/dep/index.js
SH
chmod +x "$T/shim/npm"; export KIT_TEST_NPM_LOG="$T/npm.log"; : > "$KIT_TEST_NPM_LOG"
PATH="$T/shim:$PATH"
wt1="$(cd "$T" && bash "$ROOT/bin/new-task-worktree.sh" taskrepo feat/deps1 >/dev/null 2>&1; echo "$KIT_WORKTREE_DIR/taskrepo__feat-deps1")"
printf '{"name":"x"}' > "$wt1/package.json"; printf '{"lockfileVersion":3}' > "$wt1/package-lock.json"
git -C "$wt1" add package.json package-lock.json; git -C "$wt1" commit -q -m deps; git -C "$wt1" push -q origin feat/deps1 2>/dev/null
assert_exit 1 "--check says miss before the first install" bash "$ROOT/bin/wt-deps.sh" --check "$wt1"
bash "$ROOT/bin/wt-deps.sh" "$wt1" >/dev/null 2>&1
assert_file "$wt1/node_modules/dep/index.js" "first worktree: installed once"
assert_eq 1 "$(wc -l < "$KIT_TEST_NPM_LOG" | tr -d ' ')" "npm ran exactly once"
assert_exit 0 "--check says hit after the install" bash "$ROOT/bin/wt-deps.sh" --check "$wt1"
git -C "$repo" worktree add -q "$T/wt-b" -b feat/deps2 feat/deps1
out="$(bash "$ROOT/bin/wt-deps.sh" "$T/wt-b" 2>&1)"
assert_file "$T/wt-b/node_modules/dep/index.js" "second worktree gets node_modules"
assert_eq 1 "$(wc -l < "$KIT_TEST_NPM_LOG" | tr -d ' ')" "second worktree did NOT run npm"
if [ "$(uname -s)" = Darwin ]; then assert_contains "$out" "cloned" "second worktree is a clone from the cache"; fi
echo "// changed in clone" >> "$T/wt-b/node_modules/dep/index.js"
assert_eq "module.exports=1" "$(cat "$wt1/node_modules/dep/index.js")" "writing in the clone does not touch the original (copy-on-write)"
# hook mode: untrusted -> does nothing at all
git -C "$repo" worktree add -q "$T/wt-c" -b feat/deps3 feat/deps1
WT_DEPS_HOOK=1 bash "$ROOT/bin/wt-deps.sh" "$T/wt-c" >/dev/null 2>&1
assert_no_file "$T/wt-c/node_modules" "hook mode on an untrusted repo does nothing"
git -C "$repo" remote set-url origin https://github.com/acme/taskrepo.git
git -C "$T/wt-c" config remote.origin.url https://github.com/acme/taskrepo.git 2>/dev/null
assert_no_file "$T/wt-c/node_modules" "still nothing: KIT_TRUSTED_ORGS is empty"

finish
