# workspace-hygiene.sh

The sweep you schedule (cron or launchd, hourly is fine) or run by hand. It removes what is provably done and reports everything else.

```bash
workspace-hygiene.sh [--repo <owner/repo>] [--skip <path>] [--dry-run]      # or DRY_RUN=1
```

Full sweep, in order:

1. Runs [`worktree-cleanup.sh`](worktree-cleanup.md).
2. Removes worktree directories whose branch is merged **and** whose tree is clean, unless a process has its working directory inside (checked with `lsof`) or it is the `--skip` path.
3. Reports orphan directories (named `<repo>__<slug>` under the worktree root, not registered with git, not inside any repo). A name is not proof of ownership, so a **non-empty orphan is never deleted**; only an empty one is removed. Group folders are never candidates, and names such as `__tests__` never match.
4. Drops `node_modules` from merged-but-dirty trees (rebuildable) and reports the dirty ones with age and size. It never deletes them.
5. Lists stashes across repos (parked work you may have forgotten) and the worktree disk total.
6. Alerts through `kit_notify` when something was removed, more than two trees are dirty, or free space is below `KIT_MIN_FREE_GB` (6 hour cooldown).

`--repo <owner/repo>` is the fast mode the `post-merge-auto-cleanup` hook uses: only worktrees whose origin matches, one fetch, no orphan removal, no stash scan, no alert.

`--dry-run` is truly dry: nothing is removed, stripped, queued, stamped or alerted (alerts print as "not sent"), `--dry-run` is passed to `worktree-cleanup.sh`, and the digest says "would remove".

One sweep at a time: a second run exits at once; a repo-scoped run that finds a sweep busy queues its slug for the running sweep. A `df` that does not answer turns the whole run into a dry run. Unknown flags exit 2 and `--help` acts on nothing.
