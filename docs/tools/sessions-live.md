# sessions-live.sh

"Who else is working right now?" Lists Claude Code sessions active in the last `WINDOW_MIN` minutes (default 15) by reading transcript modification times under `~/.claude/projects`. A live session streams to its transcript continuously, so the modification time is the heartbeat; there is no registry to drift.

```bash
sessions-live.sh            # table: session, idle time, cwd, branch
sessions-live.sh --json     # machine readable
WINDOW_MIN=60 sessions-live.sh
```

Needs `jq`. `new-task-worktree.sh` calls it to warn you when another live session is already in the repo.
