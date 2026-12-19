# Session continuity

## kit handoff

Every session keeps its OWN handoff file with five sections (Goal, Current state, Done, In progress, Left to do): `<repo>/.handoff/<session-id>.md`, or `~/.claude/handoff/<session-id>.md` outside a repo. One file per session, because a shared path let two parallel sessions silently destroy each other's state.

```bash
kit handoff ensure | show | path | menu [N] | prune [--days 14] [--dry-run]
```

Two hooks (wired by the plugin and by `install.sh`; both always exit 0): **SessionStart** shows a MENU (date and goal line) of other sessions' filled handoffs and tells the agent not to read any of them unless you pick one: sessions in one folder do different work, so "newest" is not "relevant". **PreCompact** reminds the agent to flush its handoff before the context is compacted. The SessionStart hook creates no file by default; set `KIT_HANDOFF_AUTOCREATE=1` to have it create the template. Add `.handoff/` to `.gitignore`. `prune` is explicit: nothing is deleted on its own. `block-handoff-clobber` already stops a session writing another session's file.

## kit loop-watchdog

```bash
kit loop-watchdog --name NAME [--max-restarts-per-hour 6] [--progress-file F | --progress-cmd CMD] [--max-no-progress 2] [--restart-delay 5] [--always] -- <command...>
```

A restart-on-exit supervisor that cannot run forever blind. It stops when a run ends without progress (the progress file or command output did not change), when more than N restarts happened in the last hour, when `loops/<name>/stop` or `$KIT_STATE_DIR/loop.stop` exists, or when the command writes `loops/<name>/done`. Exit 0 finished | 3 no progress | 4 restart cap | 5 stop file. Every stop is announced through `KIT_NOTIFY_CMD`. `--status` shows the counters.

## kit hung-job-guard

```bash
kit hung-job-guard run --name NAME --ceiling SECONDS -- <command...>   # registers the pid, runs it
kit hung-job-guard sweep [--dry-run]                                    # kills registered jobs past their ceiling
```

A scheduled job that wedges goes quiet instead of failing. Register long jobs with a ceiling; run `sweep` from cron. It only ever signals a pid that `run` recorded (never a process found by name), TERMs the child tree and KILLs after 3 seconds, drops records whose process is gone, and ignores records older than a week (their pid may be recycled).
