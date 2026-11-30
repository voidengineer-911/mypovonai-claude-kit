# Security

## Reporting a vulnerability

Please do not open a public issue for a security problem. Use GitHub's private vulnerability reporting on this repository (Security tab, "Report a vulnerability"). Include the version or commit, what you did, and what happened. You will get an acknowledgement within a week.

## What the kit touches

- It writes to `~/.claude/kit/`, `~/.claude/skills/` (symlinks) and `~/.claude/settings.json`. `install.sh` backs the settings file up first (`settings.json.kit-backup-<timestamp>`), refuses to touch a file that is not valid JSON, and writes atomically. `uninstall.sh` removes only entries whose command points into the kit.
- It makes no network calls of its own. `gh` (merged-PR checks) and `git fetch` run as you, with your credentials. `KIT_NOTIFY_CMD` runs whatever command you configure.
- It sends nothing anywhere by default; alerts print to stdout.

## Trust boundaries

- **`kit.conf` is data, never code.** The loader does not source it: it reads only `KEY=value` lines for a fixed list of `KIT_*` keys, takes values literally (no `$(...)`, no variable expansion; only a leading `~/` becomes your home), and ignores anything else with a warning. Pinned by tests that put command substitutions and `; touch` payloads in the file.
- **Agents cannot switch the guards off.** The `protect-config` hook denies, for the file tools and for Bash (redirections `>`, `>>`, `&>`, `tee`, `cp`, `mv`, `install`, `ln`, `rm`, `touch`, `chmod`, `truncate`, `dd of=`, `rsync`, `sed -i`, `perl -i`, editors), any write to a file named `kit.conf`, anything under `~/.claude/kit/`, **every** `settings*.json` inside a `.claude` directory (user and project; no content filter, so nothing to bypass), and the installed plugin copy under `~/.claude/plugins/`. Names are compared case-insensitively and after resolving symlinks and `..`. A writer aimed at `~/.claude`, a parent of it, or a directory that holds a protected path (`rm -rf ~/.claude`, `cp x ~/.claude/kit/`) is denied, as are `<>`, `>|`, `>&` and `exec 3>file` redirections. **Fail closed:** a command the parser cannot read (an unbalanced quote, say) is denied when its raw text mentions a protected name, and allowed otherwise. A disable list read from `kit.conf` cannot switch `protect-config` itself off. **You change these files by hand, outside Claude Code.** `KIT_DISABLED_HOOKS` in the process environment is accepted as human-set: put it in your shell profile (never let an agent export it). Residual (same limit as above): a script, `python -c` or a command assembled at run time is not inspected.
- `KIT_NOTIFY_CMD` is a command you chose and it is executed by the alert tools; that is why writes to `kit.conf` are denied above.
- **Automatic actions are gated.** The post-worktree hook only acts on a repo whose `origin` is an exact `github.com` URL owned by an org in `KIT_TRUSTED_ORGS` **and** that lives under `KIT_PROJECTS_DIR` or `KIT_WORKTREE_DIR`. The default list is empty, so by default it does nothing. Even then it only clones an existing cache entry and never runs `npm`, `pnpm` or `yarn`: package managers execute repo-controlled code (lifecycle scripts, `.npmrc`, registries). You can still run `wt-deps.sh <dir>` yourself on a repo you trust.
- **Cache restore is path-checked.** `wt-deps.sh` refuses manifest entries with `..`, absolute paths, symlinked parents or paths that do not end in `node_modules`.
- **Destructive tools are conservative by design.** A worktree is removed only when merged (per git ancestry or a merged PR at the exact tip, or identical content in the default branch), clean (modified, untracked and non-junk ignored files all count), untouched for a while, and (for workspace-hygiene.sh) not the working directory of any process. Removal never overrides git's own refusal. Any uncertainty (GitHub unreachable, `df` silent, unreadable state) means keep.
- **Hooks are guard rails, not a sandbox.** These hooks are guard rails against common agent mistakes, not a sandbox against a deliberately malicious agent — a script, `python -c`, or a command built at run time is not inspected. They tokenise the command Claude Code is about to run; they reduce honest mistakes, they do not stop a hostile one.

## Supported versions

Only the latest release.
