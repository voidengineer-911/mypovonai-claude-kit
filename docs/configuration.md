# Configuration

All settings live in `kit.conf`. `install.sh` (or `kit config`, for plugin and Homebrew installs) copies it to `~/.claude/kit/kit.conf` once and never overwrites your edits. The loader (`lib/kit-config.sh`) looks for the first existing file of `$KIT_CONF`, `~/.claude/kit/kit.conf`, `<kit dir>/kit.conf`, then fills any key still unset with the default below. A value already in the environment wins over the file, so `KIT_PROJECTS_DIR=/x worktree-cleanup.sh` works for one run.

`kit.conf` is **data, not a script**: it is parsed, never sourced. Only lines `KEY=value` for the keys in the table are read; the value is literal (one pair of surrounding quotes is removed, a leading `~/` becomes your home directory, nothing else is expanded, so `$(...)` and `$HOME` stay as typed). Any other line or key is ignored with a warning on stderr. The environment wins over the file.

**Edit it by hand, outside Claude Code.** The `protect-config` hook denies an agent's writes to `kit.conf`, `~/.claude/kit/` and every `.claude/settings*.json`, so an agent cannot switch the guards off. `KIT_DISABLED_HOOKS` set in the Claude Code process environment is honoured (it is human-set): put it in your shell profile. A disable list read from `kit.conf` does not apply to `protect-config`.

| Key | Default | Meaning |
|---|---|---|
| `KIT_PROJECTS_DIR` | `~/projects` | Where your checkouts live. Repos are found below it. |
| `KIT_WORKTREE_DIR` | `$KIT_PROJECTS_DIR/_worktrees` | Where task worktrees (`<repo>__<branch-slug>`) are created. |
| `KIT_SCAN_DEPTH` | `4` | How many directory levels below `KIT_PROJECTS_DIR` to look for repos. |
| `KIT_TRUSTED_ORGS` | empty | GitHub owners whose repos the *automatic* hooks may act on (space separated). Empty means the post-worktree dependency clone does nothing. |
| `KIT_DEPS_CACHE` | `~/.cache/wt-deps` | Dependency cache. Must share an APFS volume with the worktrees for clones. |
| `KIT_STATE_DIR` | `~/.claude/kit/state` | Locks, queues and the post-merge log. |
| `KIT_MIN_FREE_GB` | `30` | `new-task-worktree.sh` refuses below this much free space; `WT_OVERRIDE=1` ignores it once. |
| `KIT_VERSION` | `0.2.0` | Read only (set by the loader; `kit --version`). |
| `KIT_DISABLED_HOOKS` | empty | Hooks to switch off, comma separated, names without `.sh`. Honoured at runtime by every hook and by `install.sh`. |
| `KIT_PARK_ROOTS` | `0` | `1` lets `worktree-cleanup.sh` park each root checkout on its default branch. |
| `KIT_NOTIFY_CMD` | empty | Alert command. Empty prints `[title] body` to stdout. |
| `KIT_MEMORY_DIR` | `~/.claude/memory` | Where `kit memory` keeps lessons (`MEMORY.md` + one file per lesson). Not under `~/.claude/kit/`, which agents may not write. |
| `KIT_MEMORY_INJECT` | `0` | Set to `1` to put the index in Claude session context. Leave off for local-only storage. |
| `KIT_RESTORE_DRILL_CMD` | empty | The command `kit restore-drill` runs (must print `PASS` and exit 0). Empty = not configured, the drill refuses to run (exit 3). |

## Alerts

When `KIT_NOTIFY_CMD` is set it is run as `sh -c "$KIT_NOTIFY_CMD" kit-notify "<title>" "<body>"`, so the title is `$1` and the body is `$2`; they are also exported as `KIT_NOTIFY_TITLE` and `KIT_NOTIFY_BODY`. A failing command is reported on stderr and never fails the tool that raised the alert.

```bash
# macOS banner (text is passed to AppleScript as arguments, never spliced into the script)
KIT_NOTIFY_CMD='"$KIT_HOME/bin/notify-macos.sh" "$1" "$2"'
# any webhook
KIT_NOTIFY_CMD='curl -fsS --data-urlencode "text=$1: $2" https://example.com/hook'
```

Alerts are raised by `workspace-hygiene.sh` (cleanup digest, low disk) and `blast-radius.sh`.

## Per-run environment variables

- `new-task-worktree.sh`: `WT_SKIP_DEPS=1`, `WT_OVERRIDE=1`, `WT_MIN_FREE_GB`, `WT_REPORT=1`
- `wt-deps.sh`: `WT_DEPS_REPLACE=1`, `WT_DEPS_REFRESH=1`, `WT_DEPS_KEEP=<n>`, `WT_DEPS_PRISMA_GENERATE=0`, `WT_DEPS_BUILD_WORKSPACES=0`
- `workspace-hygiene.sh`, `blast-radius.sh`: `DRY_RUN=1`
- `worktree-cleanup.sh`: `WORKTREE_FRESH_MIN` (minutes a tree must be untouched, default 120)
- `block-worktree-install`: prefix a command with `WT_ALLOW_INSTALL=1` to let one deliberate install through
