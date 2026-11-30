# Hooks

Claude Code hooks that block (PreToolUse, exit 2) or help (PostToolUse) around common destructive mistakes. Install them as the **plugin** (`hooks/hooks.json`, paths use `${CLAUDE_PLUGIN_ROOT}`) or with `install.sh`, which registers all ten in `~/.claude/settings.json`. Every hook fails **open** on a payload it cannot parse: a guard that blocks on its own confusion gets switched off.

Bash commands are split the way the shell does (`lib/kitcmd.py`): on newlines, `;`, `&&`, `||`, `|`, with subshell and brace openers, `VAR=1` prefixes, wrappers such as `sudo`/`env` and absolute paths (`/usr/bin/git`) stripped, and heredoc bodies skipped. Tokens are compared for equality, never substring-matched, so `git commit -m "do not use git add -A"` stays legal.

| Hook | Event / tool | Blocks | Allows |
|---|---|---|---|
| `block-git-add-all` | PreToolUse Bash | `git add -A`, `--all`, `.`, `-Av` | `git add src/file.ts`, `git add ./src/file.ts` |
| `block-no-verify` | PreToolUse Bash | `--no-verify`, `-n` on commit/push/merge/rebase/am/cherry-pick/revert, `-c core.hooksPath=...` | `git log -n 5`, a commit message that mentions the flag |
| `block-pkill-pattern` | PreToolUse Bash | `pkill`, `killall` (kill by name ends other sessions' processes); `lockf`/`flock` wrapped around `git push` (deadlocks with a pre-push hook that takes the same lock) | `kill <pid>` |
| `block-root-checkout-commit` | PreToolUse Bash | `git commit` in a repo's main checkout while on `main`/`master` (follows `cd X &&` and `git -C X`) | commits in a linked worktree or on any other branch |
| `block-stash-pop` | PreToolUse Bash | `git stash pop`, bare `git stash`, `save`, `clear`, `push` without `-m` (the stash stack is shared by every worktree of a repo) | `push -m <tag>`, `list`, `show`, `apply`, `drop`, `branch` |
| `block-worktree-install` | PreToolUse Bash | a bare `npm ci` / `npm install` / `pnpm install` / `yarn install` at the root of a linked worktree **when a complete cache entry exists** (tells the agent to run `wt-deps.sh`) | `npm install <pkg>`, a cache miss, the root checkout, `WT_ALLOW_INSTALL=1 npm ci` |
| `block-handoff-clobber` | PreToolUse Write/Edit/MultiEdit/NotebookEdit | writing `.handoff/<uuid>.md` or `handoff/<uuid>.md` that belongs to another session, or a subagent writing the controller's bare `<uuid>.md` (a subagent must use `<uuid>-<role>.md`) | your own file, any other path |
| `protect-config` | PreToolUse Write/Edit/MultiEdit/NotebookEdit **and Bash** | any write (file tools; Bash redirections, `tee`, `cp`, `mv`, `install`, `ln`, `rm`, `touch`, `chmod`, `truncate`, `dd of=`, `rsync`, `sed -i`, editors) to `kit.conf`, `~/.claude/kit/`, every `.claude/settings*.json` (user and project, no content filter), `~/.claude/plugins/` (case-insensitive; also writers aimed at `~/.claude` or a directory holding these, and `<>`, `>|`, `>&`, `exec 3>file` redirections; an unparseable command mentioning them is denied); also editing an **existing** lint, format, `tsconfig`, test-runner, secret-scanner or git-hook config, or `.gitignore` (the cheapest way to turn a red run green is to loosen the rule) | creating a config that does not exist yet, any other file |
| `post-worktree-deps` | PostToolUse Bash / EnterWorktree | nothing | after a worktree is created, runs `wt-deps.sh` in hook mode (trusted orgs only, clone-only) and tells the agent what happened |
| `post-merge-auto-cleanup` | PostToolUse Bash | nothing | after a real `gh pr merge` (not `--auto`) **on a repo owned by `KIT_TRUSTED_ORGS`** (default none: does nothing), starts `workspace-hygiene.sh --repo <slug> --skip <this session's tree>` detached; log in `$KIT_STATE_DIR/post-merge-cleanup.log` |

`protect-config` fails closed when it cannot `stat` the path. The PostToolUse hooks always exit 0.

The hook payload contract is Claude Code's: JSON on stdin with `tool_name`, `tool_input`, `cwd`, `session_id`. `block-handoff-clobber` rule 2 relies on `agent_id` / `agent_type` being present on subagent calls; where a Claude Code version omits them that rule does nothing (rule 1 only needs `session_id`).

To disable one hook, list it in `KIT_DISABLED_HOOKS` in `kit.conf` (comma separated, names without `.sh`). Each hook checks it at runtime and does nothing, and `install.sh` leaves it out of `settings.json` (removing an earlier entry). Deleting the entry from `settings.json` also works until the next `install.sh` run without the variable.

`-n` counts as `--no-verify` only for `git commit` and `git am` (combined flags such as `-nm` are read; `-C dir` and `-c k=v` are skipped when finding the subcommand). `git push -n`, `cherry-pick -n` and `revert -n` stay legal.

These hooks are guard rails against common agent mistakes, not a sandbox against a deliberately malicious agent — a script, `python -c`, or a command built at run time is not inspected. Known limit: the guards read the command text. A command built inside `$(...)` within double quotes, or by `eval`/a script, is not seen.

## Denial log and `kit doctor`

Every deny appends one line to `$KIT_STATE_DIR/denials.log` (time, hook, a fixed reason, project folder name; never the command). `kit stats` summarises it and `kit doctor` proves each guard still fires. See [kit.md](kit.md).

## Session hooks (v0.2, never block)

| Hook | Event | Does |
|---|---|---|
| `handoff-session-start` | SessionStart | shows a MENU of other sessions' filled handoff files (date, goal), tells the agent not to read any on its own; creates no file unless `KIT_HANDOFF_AUTOCREATE=1` |
| `handoff-precompact` | PreCompact | reminds the agent to flush its handoff before the context is compacted |
| `memory-index` | SessionStart | prints the root `MEMORY.md` of `kit memory` (only the index, cut at ~24 KB); nothing when there is no memory yet |

All three always exit 0 and honour `KIT_DISABLED_HOOKS`. `kit doctor` runs each with a synthetic payload and checks that it exits 0.
