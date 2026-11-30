# kit

The single entry point. Every subcommand is a thin wrapper over a tool in `bin/`, so the tools keep working on their own.

| Command | Does |
|---|---|
| `kit new <repo> <branch>` | [`new-task-worktree.sh`](new-task-worktree.md): a worktree for a task, deps cloned |
| `kit clean [--dry-run]` | [`workspace-hygiene.sh`](workspace-hygiene.md): remove merged + clean worktrees; `--dry-run` changes nothing |
| `kit sessions [--json]` | [`sessions-live.sh`](sessions-live.md): which Claude sessions are live |
| `kit sweep <owner/repo> <pr\|a..b>` | [`blast-radius.sh`](blast-radius.md); `kit sweep <pr>` inside a repo reads the repo from `origin` |
| `kit doctor [--quiet]` | dependencies, hook registration, every guard fires; exit 1 on a problem |
| `kit stats [--days N]` | what the guards blocked (default 7 days) |
| `kit config` | create `~/.claude/kit/kit.conf` from the template if missing, print its path |
| `kit help` | lists the commands above and every `bin/kit-<name>` pack command |
| `kit <name> ...` | runs `bin/kit-<name>`: merge-gate, pin-actions, dead-gate-detect, host-lock, changelog-assemble, relabel-after-review, safe-to-admin-merge, gate-guard, merge-train, drain, fleet-dep-audit, scan-lockfile, check-provenance, handoff, loop-watchdog, hung-job-guard, memory, encode-lesson, check-originality, skill-comply, restore-drill, statusline. See [merge-safety](merge-safety.md), [pr-flow](pr-flow.md), [supply-chain](supply-chain.md), [session](session.md), [../memory.md](../memory.md), [extras](extras.md) |
| `kit --version` | `kit 0.2.0` |

## kit doctor

1. **Dependencies**: `git` and `python3` are required; `jq` and `gh` produce a warning when missing.
2. **Registration**: looks for this kit's hook paths in `~/.claude/settings.json` and the project's `.claude/settings*.json`, and for the plugin in `enabledPlugins`. Warns when both register the hooks (each guard would run twice). Warns when `KIT_DISABLED_HOOKS` is set.
3. **Every guard fires**: feeds each hook a synthetic bad input (must exit 2) and a good one (must exit 0), in a throwaway directory and state dir, so nothing real is executed or logged. `block-root-checkout-commit` and `block-worktree-install` use a throwaway repo. A hook that stopped working fails the run. Disabled hooks are listed, not failed.
4. **Last 20 denials** from the denial log.

`--quiet` prints only failures; the exit code is the result, which makes it usable in CI or a login script.

## kit stats

```
┌──────────────────────────────────────────────────────────┐
│ mypovonai-claude-kit 0.2.0                               │
│ blocked 7 agent mistakes in the last 7 days              │
├──────────────────────────────────────────────────────────┤
│ block-git-add-all              4  ████████████████████   │
│ block-no-verify                2  ██████████             │
│ block-stash-pop                1  █████                  │
└──────────────────────────────────────────────────────────┘
```

## The denial log

Each hook appends one tab-separated line when it denies: `ISO-UTC-time  hook  fixed-reason  project-folder-name`, to `$KIT_STATE_DIR/denials.log` (default `~/.claude/kit/state/denials.log`). The reason is a fixed phrase per hook; **the command and its arguments are never written** (they can hold secrets). The file is trimmed to its last 2000 lines at 1 MB. Delete it any time.
