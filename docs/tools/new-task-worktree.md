# new-task-worktree.sh

One git worktree per task, so parallel Claude sessions never share a checkout.

```bash
new-task-worktree.sh <repo-name> <branch>
new-task-worktree.sh my-app feat/login
```

`<repo-name>` is the directory name of a repo below `KIT_PROJECTS_DIR`. The worktree lands in `$KIT_WORKTREE_DIR/<repo>__<branch-with-slashes-as-dashes>`, branched from a fresh `origin/<default branch>` (main, master or whatever origin says).

What it does, in order:

1. Resolves the repo (`kit_resolve_repo`) and warns if other live Claude sessions are in it (`sessions-live.sh`, advisory).
2. Refuses with exit 3 when the volume has less than `KIT_MIN_FREE_GB` free (`WT_OVERRIDE=1` ignores the floor once; `WT_REPORT=1` adds a space breakdown).
3. Fetches, creates the worktree and branch (or reuses an existing branch), and makes one empty start commit. That commit matters: a new branch with zero commits is indistinguishable from a fully merged one by ancestry alone, and a reaper once deleted a fresh worktree because of it.
4. If the worktree has a `package.json`, runs [`wt-deps.sh`](wt-deps.md) (skip with `WT_SKIP_DEPS=1`).

It is idempotent: a second call prints `already exists`. It never touches the root checkout.

Exit codes: 0 ok · 1 repo not found or not a git repo · 3 disk floor.
