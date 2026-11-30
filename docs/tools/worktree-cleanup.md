# worktree-cleanup.sh

Tidies worktrees and merged branches across every repo it can find, and parks each root checkout back on its default branch.

```bash
worktree-cleanup.sh [--dry-run]
```

`--dry-run` (or `DRY_RUN=1`) prints what it would remove, delete or change and changes nothing: no prune, no checkout, no pull, no removal, no branch deletion (remote-tracking refs are still fetched).

Repos are discovered, not listed: every git repo below `KIT_PROJECTS_DIR`, plus every repo named by an existing worktree directory. It exits 1 (and says so) when discovery finds zero repos, instead of reporting a clean run that scanned nothing.

Per repo:

1. `git worktree prune`, one fetch of the default branch (read from `origin/HEAD`, so `main`, `master` and others all work).
2. **Opt in only** (`KIT_PARK_ROOTS=1`): if the root checkout has no tracked local changes, fast-forwards it on its default branch (or checks that branch out). Off by default because it changes a checkout you did not name.
3. Removes a worktree only when **all** hold: its branch is merged (see below), `wt_dirty_count` is 0 (no modified, untracked or non-junk ignored files), and it was untouched for `WORKTREE_FRESH_MIN` minutes (default 120). Removal uses plain `git worktree remove` without an override, so git itself refuses atomically if a file appeared in the meantime.
4. Deletes local branches already merged into `origin/<default>` that no worktree has checked out.

"Merged" comes from `lib/wt-safety.sh`: the branch is fully contained in origin's default branch **and** has commits of its own in its reflog (a brand-new branch with none is *new*, not merged), or a merged PR on GitHub (asked with a 30 s timeout) has exactly this tip, or the branch's content is already in the default branch (squash and rebase merges). If `gh` is missing or offline the answer is "keep".

It never deletes an unmerged branch and never removes a dirty or recently touched tree.
