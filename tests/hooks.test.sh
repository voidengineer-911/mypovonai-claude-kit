#!/usr/bin/env bash
# Each hook: blocks the bad command (exit 2), allows the good one (exit 0).
. "$(dirname "$0")/lib.sh"

echo "block-git-add-all"
for c in 'git add -A' 'git add .' 'git add --all' 'git add -Av' 'git -C /tmp add .' 'cd x && git add -A'; do
  assert_eq 2 "$(run_hook block-git-add-all "$(json_bash "$c")")" "blocks: $c"
done
for c in 'git add src/a.ts' 'git add ./src/a.ts' 'git commit -m "never git add -A"' 'echo git add .' 'git status'; do
  assert_eq 0 "$(run_hook block-git-add-all "$(json_bash "$c")")" "allows: $c"
done
assert_eq 0 "$(run_hook block-git-add-all 'not json')" "allows an unparseable payload (fails open)"

echo "block-no-verify"
for c in 'git commit --no-verify -m x' 'git push --no-verify' 'git commit -n -m x' 'git -c core.hooksPath=/dev/null commit -m x' 'git commit -m x --no-verify'; do
  assert_eq 2 "$(run_hook block-no-verify "$(json_bash "$c")")" "blocks: $c"
done
for c in 'git commit -m "do not use --no-verify"' 'git log -n 5' 'git commit -m x' 'git push origin main'; do
  assert_eq 0 "$(run_hook block-no-verify "$(json_bash "$c")")" "allows: $c"
done

echo "block-destructive"
for c in 'git push --force' 'git push -f origin main' 'git push origin +main' 'git reset --hard' 'git clean -fdx' 'git checkout -- .' 'git restore .' 'rm -rf /' 'rm -rf ~'; do
  assert_eq 2 "$(run_hook block-destructive "$(json_bash "$c" "$T")")" "blocks: $c"
done
for c in 'git push --force-with-lease' 'git push origin main' 'git reset --soft HEAD~1' 'git clean -n -d' 'git restore src/a.ts' 'rm -rf ./node_modules' 'git commit -m "never git push --force"'; do
  assert_eq 0 "$(run_hook block-destructive "$(json_bash "$c" "$T")")" "allows: $c"
done

echo "block-pkill-pattern"
for c in 'pkill -f node' 'killall node' 'sudo pkill node' 'lockf /tmp/l git push' 'flock /tmp/l git push origin main'; do
  assert_eq 2 "$(run_hook block-pkill-pattern "$(json_bash "$c")")" "blocks: $c"
done
for c in 'kill 1234' 'git commit -m "pkill -f x"' 'echo killall' 'git push'; do
  assert_eq 0 "$(run_hook block-pkill-pattern "$(json_bash "$c")")" "allows: $c"
done

echo "block-stash-pop"
for c in 'git stash pop' 'git stash' 'git stash save x' 'git stash clear' 'git stash push' 'git -C /tmp stash pop'; do
  assert_eq 2 "$(run_hook block-stash-pop "$(json_bash "$c")")" "blocks: $c"
done
for c in 'git stash push -m tag' 'git stash push -u -m tag' 'git stash list' 'git stash apply stash@{0}' 'git stash show' 'git commit -m "git stash pop"'; do
  assert_eq 0 "$(run_hook block-stash-pop "$(json_bash "$c")")" "allows: $c"
done

echo "block-root-checkout-commit"
repo="$(make_repo rootrepo)"
git -C "$repo" worktree add -q "$T/wt-feat" -b feat/x origin/main
assert_eq 2 "$(run_hook block-root-checkout-commit "$(json_bash 'git commit -m x' "$repo")")" "blocks a commit in the root checkout on main"
assert_eq 2 "$(run_hook block-root-checkout-commit "$(json_bash "git -C $repo commit -m x" /)")" "blocks git -C <root> commit"
assert_eq 2 "$(run_hook block-root-checkout-commit "$(json_bash "cd $repo && git commit -m x" /)")" "blocks cd <root> && git commit"
assert_eq 0 "$(run_hook block-root-checkout-commit "$(json_bash 'git commit -m x' "$T/wt-feat")")" "allows a commit in a linked worktree"
assert_eq 0 "$(run_hook block-root-checkout-commit "$(json_bash 'git status' "$repo")")" "allows non-commit commands in the root"
git -C "$repo" checkout -q -b scratch
assert_eq 0 "$(run_hook block-root-checkout-commit "$(json_bash 'git commit -m x' "$repo")")" "allows a commit on a non-main branch"
git -C "$repo" checkout -q main
assert_eq 0 "$(run_hook block-root-checkout-commit "$(json_bash 'git commit -m x' "$T")")" "allows outside a repo (fails open)"

echo "block-worktree-install"
printf '{}' > "$T/wt-feat/package.json"; printf '{}' > "$T/wt-feat/package-lock.json"
printf '#!/bin/sh\nexit 0\n' > "$T/deps-hit"; printf '#!/bin/sh\nexit 1\n' > "$T/deps-miss"
export WT_DEPS_BIN="$T/deps-hit"
assert_eq 2 "$(run_hook block-worktree-install "$(json_bash 'npm ci' "$T/wt-feat")")" "blocks npm ci in a worktree on a cache hit"
assert_eq 2 "$(run_hook block-worktree-install "$(json_bash 'pnpm install' "$T/wt-feat")")" "blocks pnpm install on a cache hit"
assert_eq 0 "$(run_hook block-worktree-install "$(json_bash 'npm install lodash' "$T/wt-feat")")" "allows adding a dependency"
assert_eq 0 "$(run_hook block-worktree-install "$(json_bash 'WT_ALLOW_INSTALL=1 npm ci' "$T/wt-feat")")" "allows with WT_ALLOW_INSTALL=1"
assert_eq 0 "$(run_hook block-worktree-install "$(json_bash 'npm ci' "$repo")")" "allows npm ci in the root checkout"
assert_eq 0 "$(run_hook block-worktree-install "$(json_bash 'npm test' "$T/wt-feat")")" "allows other npm commands"
export WT_DEPS_BIN="$T/deps-miss"
assert_eq 0 "$(run_hook block-worktree-install "$(json_bash 'npm ci' "$T/wt-feat")")" "allows npm ci on a cache MISS (it fills the cache)"
unset WT_DEPS_BIN

echo "block-handoff-clobber"
A=11111111-1111-1111-1111-111111111111; B=22222222-2222-2222-2222-222222222222
assert_eq 2 "$(run_hook block-handoff-clobber "$(json_write Write "/r/.handoff/$A.md" "$B")")" "blocks writing another session's handoff"
assert_eq 0 "$(run_hook block-handoff-clobber "$(json_write Write "/r/.handoff/$A.md" "$A")")" "allows writing your own handoff"
assert_eq 2 "$(run_hook block-handoff-clobber "$(json_write Write "/r/.handoff/$A.md" "$A" reviewer)")" "blocks a subagent writing the controller handoff"
assert_eq 0 "$(run_hook block-handoff-clobber "$(json_write Write "/r/.handoff/$A-reviewer.md" "$A" reviewer)")" "allows a subagent writing <session>-<role>.md"
assert_eq 0 "$(run_hook block-handoff-clobber "$(json_write Write "/r/src/app.ts" "$A")")" "allows unrelated files"

echo "protect-config"
echo '{}' > "$T/tsconfig.json"; echo '{}' > "$T/eslint.config.js.exists"; : > "$T/.gitignore"
assert_eq 2 "$(run_hook protect-config "$(json_write Edit "$T/tsconfig.json")")" "blocks editing an existing tsconfig.json"
assert_eq 2 "$(run_hook protect-config "$(json_write Write "$T/.gitignore")")" "blocks editing an existing .gitignore"
assert_eq 0 "$(run_hook protect-config "$(json_write Write "$T/eslint.config.js")")" "allows CREATING a config that does not exist"
assert_eq 0 "$(run_hook protect-config "$(json_write Edit "$T/app.ts")")" "allows ordinary files"

echo "post-worktree-deps (PostToolUse)"
printf '#!/bin/sh\necho "$1" >> "%s"\nexit 0\n' "$T/deps.log" > "$T/deps-log"
export WT_DEPS_BIN="$T/deps-log"
rm -f "$T/deps.log"
assert_eq 0 "$(run_hook post-worktree-deps "$(json_bash "git -C $repo worktree add $T/wt-two -b feat/two origin/main" "$T")")" "never fails the tool"
git -C "$repo" worktree add -q "$T/wt-two" -b feat/two origin/main; printf '{}' > "$T/wt-two/package.json"
run_hook post-worktree-deps "$(json_bash "git -C $repo worktree add $T/wt-two -b feat/two origin/main" "$T")" >/dev/null
if is_windows; then skip "the logged worktree path is compared as a bash-style /c/... string; Windows tools print C:/..."; else assert_contains "$(cat "$T/deps.log" 2>/dev/null)" "$T/wt-two" "runs wt-deps for a new worktree that has a package.json"; fi
rm -f "$T/deps.log"
run_hook post-worktree-deps "$(json_bash 'git status' "$T")" >/dev/null
assert_no_file "$T/deps.log" "ignores other commands"
unset WT_DEPS_BIN

echo "post-merge-auto-cleanup (PostToolUse)"
printf '#!/bin/sh\necho "$@" >> "%s"\n' "$T/hyg.log" > "$T/hyg"
export POST_MERGE_HYGIENE_BIN="$T/hyg" KIT_TRUSTED_ORGS="o"; rm -f "$T/hyg.log"
assert_eq 0 "$(run_hook post-merge-auto-cleanup "$(json_bash 'gh pr merge 12 -R o/r --squash' "$T")")" "exits 0 on a real merge"
sleep 1
assert_contains "$(cat "$T/hyg.log" 2>/dev/null)" "--repo o/r" "starts the repo-scoped sweep for a real gh pr merge"
rm -f "$T/hyg.log"
run_hook post-merge-auto-cleanup "$(json_bash 'git commit -m "gh pr merge 1 -R o/r"' "$T")" >/dev/null
run_hook post-merge-auto-cleanup "$(json_bash 'gh pr merge 12 -R o/r --auto' "$T")" >/dev/null
sleep 1
assert_no_file "$T/hyg.log" "ignores a commit message and --auto merges"
unset POST_MERGE_HYGIENE_BIN KIT_TRUSTED_ORGS

finish
