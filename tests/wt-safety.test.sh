#!/usr/bin/env bash
# wt-safety + the reapers: a dirty, new or unmerged worktree is NEVER removed; a merged + clean one is.
. "$(dirname "$0")/lib.sh"
export KIT_HOME="$ROOT"
# shellcheck source=../lib/wt-safety.sh
. "$ROOT/lib/wt-safety.sh"

# a gh that is "offline": the verdict must never be `merged` on that alone
printf '#!/bin/sh\nexit 1\n' > "$T/gh-offline"; chmod +x "$T/gh-offline"
export HYGIENE_GH="$T/gh-offline"

repo="$(make_repo app)"
mkdir -p "$KIT_WORKTREE_DIR"
mk_wt() {  # <slug> [commit-count]: a worktree app__<slug> on branch <slug> off origin/main with N own commits
  local slug="$1" n="${2:-1}" wt="$KIT_WORKTREE_DIR/app__$1" i
  git -C "$repo" worktree add -q "$wt" -b "$slug" origin/main
  for ((i=0; i<n; i++)); do echo "$slug $i" > "$wt/$slug-$i.txt"; git -C "$wt" add "$slug-$i.txt"; git -C "$wt" commit -q -m "c$i"; done
  printf '%s' "$wt"
}
merge_into_main() {  # fast-forward main on origin to <branch>
  git -C "$repo" push -q origin "$1:main" 2>/dev/null; git -C "$repo" fetch -q origin
}

echo "wt_dirty_count"
w="$(mk_wt dirtytest)"
assert_eq 0 "$(wt_dirty_count "$w")" "clean tree counts 0"
echo x > "$w/untracked.txt"
assert_eq 1 "$(wt_dirty_count "$w")" "an untracked file counts"
echo y >> "$w/README.md"
assert_eq 2 "$(wt_dirty_count "$w")" "a modified file counts too"
echo "node_modules/" >> "$(git -C "$w" rev-parse --path-format=absolute --git-path info/exclude)"
mkdir -p "$w/node_modules/x"; echo z > "$w/node_modules/x/i.js"
assert_eq 2 "$(wt_dirty_count "$w")" "ignored junk (node_modules) does not count"

echo "wt_merge_verdict"
w="$(mk_wt verdnew 0)"
assert_eq new "$(wt_merge_verdict "$w" o/r verdnew)" "a branch with no commit of its own is 'new', never merged"
w="$(mk_wt verdwork 1)"
assert_eq unknown "$(wt_merge_verdict "$w" o/r verdwork)" "unmerged commits + gh offline -> 'unknown' (KEEP)"
w="$(mk_wt verdmerged 1)"; merge_into_main verdmerged
assert_eq merged "$(wt_merge_verdict "$w" o/r verdmerged)" "a branch fully contained in origin/main with its own commits is 'merged'"
assert_eq unknown "$(wt_merge_verdict "$w" o/r HEAD)" "detached/unknown branch name -> 'unknown'"

echo "workspace-hygiene.sh (real sweep, KIT_PROJECTS_DIR sandbox)"
export HYGIENE_LIVE_CWDS="" WORKTREE_FRESH_MIN=0
# fresh start: remove the verdict fixtures
for s in dirtytest verdnew verdwork verdmerged; do git -C "$repo" worktree remove -f "$KIT_WORKTREE_DIR/app__$s" 2>/dev/null; git -C "$repo" branch -D "$s" -q 2>/dev/null; done
git -C "$repo" worktree prune
mdirty="$(mk_wt s-mergeddirty 1)"; mclean="$(mk_wt s-mergedclean 1)"; unm="$(mk_wt s-unmerged 1)"; newb="$(mk_wt s-new 0)"
git -C "$mdirty" push -q origin s-mergeddirty 2>/dev/null; git -C "$mclean" push -q origin s-mergedclean 2>/dev/null
# merge both merged branches (cumulative fast-forward needs both commits on one line)
git -C "$repo" fetch -q origin
git -C "$repo" checkout -q main; git -C "$repo" merge -q --no-edit s-mergeddirty s-mergedclean 2>/dev/null; git -C "$repo" push -q origin main 2>/dev/null
git -C "$repo" fetch -q origin
echo "precious uncommitted work" > "$mdirty/draft.md"
out="$(bash "$ROOT/bin/workspace-hygiene.sh" 2>&1)"; rc=$?
assert_eq 0 "$rc" "hygiene exits 0"
assert_file "$mdirty/draft.md" "merged but DIRTY tree survives with its uncommitted file"
assert_file "$unm/s-unmerged-0.txt" "unmerged tree survives"
assert_file "$newb" "brand-new tree (no commits of its own) survives"
assert_no_file "$mclean" "merged + clean tree is removed"
assert_contains "$out" "s-mergeddirty" "the dirty tree is REPORTED, not hidden"

echo "worktree-cleanup.sh never removes dirty/unmerged trees either"
out="$(bash "$ROOT/bin/worktree-cleanup.sh" 2>&1)"
assert_file "$mdirty/draft.md" "dirty tree still there after worktree-cleanup"
assert_file "$unm/s-unmerged-0.txt" "unmerged tree still there after worktree-cleanup"
assert_file "$newb" "new tree still there after worktree-cleanup"
assert_contains "$out" "kept (uncommitted changes): s-mergeddirty" "worktree-cleanup says why it kept the dirty tree"
git -C "$repo" branch --list s-unmerged | grep -q s-unmerged && ok "unmerged branch not deleted" || bad "unmerged branch deleted"

echo "workspace-hygiene.sh --help and unknown flags act on nothing"
assert_exit 0 "--help exits 0" bash "$ROOT/bin/workspace-hygiene.sh" --help
assert_exit 2 "an unknown flag exits 2" bash "$ROOT/bin/workspace-hygiene.sh" --bogus
assert_file "$mdirty/draft.md" "still intact"


echo ".env* is NOT junk: an ignored .env.local makes a tree dirty"
w="$(mk_wt envtest 1)"
echo ".env.local" >> "$(git -C "$w" rev-parse --path-format=absolute --git-path info/exclude)"
assert_eq 0 "$(wt_dirty_count "$w")" "clean before the secret file"
echo "SECRET=1" > "$w/.env.local"
assert_eq 1 "$(wt_dirty_count "$w")" "an ignored .env.local counts as work that would be lost"
git -C "$repo" worktree remove -f "$w"; git -C "$repo" branch -D envtest -q

echo "orphan sweep never deletes a non-git directory"
mkdir -p "$KIT_WORKTREE_DIR/notes__draft"; echo "my plan" > "$KIT_WORKTREE_DIR/notes__draft/plan.md"
mkdir -p "$KIT_WORKTREE_DIR/empty__orphan"
out="$(bash "$ROOT/bin/workspace-hygiene.sh" 2>&1)"
assert_file "$KIT_WORKTREE_DIR/notes__draft/plan.md" "notes__draft/plan.md survives the sweep"
assert_contains "$out" "notes__draft" "it is reported"
assert_no_file "$KIT_WORKTREE_DIR/empty__orphan" "an EMPTY orphan dir is removed"

echo "DRY RUN is truly dry"
snapshot() { { git -C "$repo" branch --list --format='%(refname:short) %(objectname)'; git -C "$repo" rev-parse HEAD; git -C "$repo" worktree list; (cd "$KIT_WORKTREE_DIR" && find . -print | sort); git -C "$repo" stash list; } | cksum; }
mclean2="$(mk_wt s-dryclean 1)"; git -C "$repo" fetch -q origin
git -C "$repo" push -q origin s-dryclean:main 2>/dev/null; git -C "$repo" fetch -q origin
mkdir -p "$KIT_WORKTREE_DIR/dry__orphan"; echo x > "$KIT_WORKTREE_DIR/dry__orphan/keep.txt"; mkdir -p "$KIT_WORKTREE_DIR/dry__empty"
before="$(snapshot)"
out="$(DRY_RUN=1 KIT_PARK_ROOTS=1 bash "$ROOT/bin/workspace-hygiene.sh" 2>&1)"
after="$(snapshot)"
assert_eq "$before" "$after" "DRY_RUN=1 hygiene: branches, HEAD, worktrees, dirs, stashes identical before/after"
assert_contains "$out" "would remove" "digest says 'would remove'"
assert_file "$mclean2" "the merged+clean tree is still there under DRY_RUN"
out="$(bash "$ROOT/bin/worktree-cleanup.sh" --dry-run 2>&1)"
assert_eq "$before" "$(snapshot)" "worktree-cleanup --dry-run: nothing changed"
assert_contains "$out" "would remove merged worktree" "cleanup prints what it would do"
assert_exit 2 "worktree-cleanup unknown flag exits 2" bash "$ROOT/bin/worktree-cleanup.sh" --bogus

echo "root parking is opt-in"
git -C "$repo" checkout -q -b parked-test
bash "$ROOT/bin/worktree-cleanup.sh" >/dev/null 2>&1
assert_eq parked-test "$(git -C "$repo" rev-parse --abbrev-ref HEAD)" "default: the root checkout is NOT moved"
KIT_PARK_ROOTS=1 bash "$ROOT/bin/worktree-cleanup.sh" >/dev/null 2>&1
assert_eq main "$(git -C "$repo" rev-parse --abbrev-ref HEAD)" "KIT_PARK_ROOTS=1 parks it on the default branch"

echo "paths with spaces"
sp="$KIT_PROJECTS_DIR/my repo"; mkdir -p "$sp"; git clone -q "$T/origin/app.git" "$sp" 2>/dev/null
git -C "$sp" worktree add -q "$T/wt with space" -b spaced origin/main
out="$(bash "$ROOT/bin/worktree-cleanup.sh" 2>&1)"; rc=$?
assert_eq 0 "$rc" "cleanup copes with spaces in repo and worktree paths"
assert_file "$T/wt with space/README.md" "a worktree with a space in its path is untouched (new branch)"

finish
