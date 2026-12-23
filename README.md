# mypovonai-claude-kit — guard rails and disk-cheap worktrees for Claude Code

Run 5 Claude Code agents on one repo without them committing on each other's branch, filling your disk with node_modules, or deleting your work.

9 guard hooks, 2 post-tool helpers, and 3 session hooks. The guards catch common agent mistakes, while each task gets its own worktree with copy-on-write dependencies on supported filesystems. New in 0.2: merge and CI safety tools, PR-flow and PR-quality automation, supply-chain audits, session handoff, a plain-markdown memory, and Windows (Git Bash). The local tools run without a daemon. Optional integrations may send data to GitHub or a configured model provider. macOS, Linux and Windows (Git Bash).

![kit demo: a worktree with cloned dependencies, an agent mistake blocked, kit stats](docs/demo.gif)

## Why

| What happens | What the kit does |
|---|---|
| Two sessions edit the same checkout; commits land on the wrong branch | `new-task-worktree.sh` gives every task its own worktree; `block-root-checkout-commit` refuses commits on the root checkout |
| Six agent worktrees each run `npm ci`, ~2.3 GB apiece, and the disk fills | `wt-deps.sh` APFS-clones a cached `node_modules` (~0.2 GB, seconds); `block-worktree-install` redirects a bare `npm ci` to it |
| A tidy-up script deletes a brand-new or half-finished worktree | `worktree-cleanup.sh` / `workspace-hygiene.sh` remove only trees that are **merged and clean**; dirty, new, unmerged trees (and ignored `.env*` files) are reported, never deleted |
| An agent runs `git add -A`, `--no-verify`, kill-by-name, `git stash pop` | one PreToolUse hook each |
| An agent "cleans up" with `git push --force`, `git reset --hard`, `git clean -fdx` or `rm -rf` of the wrong directory | `block-destructive` denies it and names the safe form (`--force-with-lease`, `reset --keep`, `clean -n`) |
| An agent turns a red run green by loosening `tsconfig.json` or `.eslintrc` | `protect-config` blocks edits to an existing gate config, by file tool or by shell |

The ~0.2 GB vs ~2.3 GB figure was measured on the author's Mac, one Node monorepo. Your numbers will differ; measure with `du -sh`.

## Install

**Release status:** this source tree identifies as `0.2.0`. The [releases page](https://github.com/voidengineer-911/mypovonai-claude-kit/releases) lists what is published. Use a tagged ref for a reproducible install and a pinned commit when adopting an unreleased workflow.

Requirements: `git`, `python3`, `bash`. macOS (APFS clones), Linux (reflink clones on btrfs/xfs/zfs, plain copies elsewhere) or Windows through Git Bash (see [docs/windows.md](docs/windows.md); Dev Drive/ReFS gives near-free copies). `gh` is used for merged-PR checks, `jq` by `kit sessions`, `graphify` optionally by `blast-radius.sh`.

### 1. Claude Code plugin (recommended, no scripts to run)

```
/plugin marketplace add voidengineer-911/mypovonai-claude-kit
/plugin install mypovonai-claude-kit@mypovonai
```

(One step on Claude Code 2.1.275 or later: `/plugin install mypovonai-claude-kit --marketplace voidengineer-911/mypovonai-claude-kit`.) This registers 14 hooks and 15 skills; no `install.sh`, no `settings.json` edits. Your settings live in `~/.claude/kit/kit.conf` (`kit config` creates it from the template). Do not also run `install.sh`: each guard would run twice (`kit doctor` warns).

### 2. Homebrew (the `kit` command; then wire it in)

```bash
brew install voidengineer-911/tap/mypovonai-claude-kit
$(brew --prefix)/opt/mypovonai-claude-kit/libexec/install.sh     # or use the plugin for hooks and skills
kit doctor
```

### 3. From a clone

```bash
git clone https://github.com/voidengineer-911/mypovonai-claude-kit
cd mypovonai-claude-kit
./install.sh --dry-run     # shows what it would do
./install.sh
export PATH="$HOME/.claude/kit/bin:$PATH"     # put `kit` and the tools on your PATH (add to ~/.zshrc)
```

`install.sh` copies the kit to `~/.claude/kit/`, backs up `~/.claude/settings.json` and merges the hook entries into it (existing entries are kept, a symlinked file stays a symlink, running it twice adds nothing), and links the skills into `~/.claude/skills/`. Then edit `~/.claude/kit/kit.conf` and restart Claude Code. Try it without touching your setup: `HOME="$(mktemp -d)" ./install.sh`. Remove it with `./uninstall.sh` (`--purge` also deletes your `kit.conf`).

Whichever way you installed: **`kit doctor`** checks the dependencies, that the hooks are registered, and that every guard blocks a synthetic bad input and allows a good one.

### What changes after install

These hooks are guard rails against common agent mistakes, not a sandbox against a deliberately malicious agent — a script file, `python -c`, or a command built at run time is not inspected. Wrappers are looked through: `bash -c "..."`, `sh -c`, `eval`, `sudo`, `env`, `xargs`, a heredoc fed to a shell and `$(...)` are checked like a plain command.

These hooks start **denying** (the agent sees the reason and must do it the safe way):

| Hook | Denies |
|---|---|
| `block-git-add-all` | `git add -A`, `--all` (and `--al`), `.`, `./`, `*`, `:/`, `..`, exclusion-only pathspecs (`git add -u` and `git commit -a` stage tracked files only and stay allowed) |
| `block-no-verify` | `--no-verify` and abbreviations git accepts (`--no-veri`), `commit -n`, `core.hooksPath` via `-c`, `--config-env`, `git config` or `GIT_CONFIG_*`, and `HUSKY=0` / `HUSKY_SKIP_HOOKS` / `SKIP=` / `LEFTHOOK=0` on a git command |
| `block-destructive` | `git push --force`/`-f`/`+ref`/`--mirror` (`--force-with-lease` is allowed), `git reset --hard`, `git checkout -f`/`switch --discard-changes`, `git checkout -- .`/`git restore .`, `git clean -f` with `-d`/`-x`/`-X`, `rm -r` of `/`, `~`, `.`, `..`, `*`, the repo root or a parent of these, or a `.git` directory |
| `block-pkill-pattern` | `pkill`, `killall`, `flock`/`lockf` around `git push` |
| `block-root-checkout-commit` | `git commit` in a repo's main checkout while on `main`/`master` |
| `block-stash-pop` | `git stash pop`, bare `git stash`, `stash clear` |
| `block-worktree-install` | a bare `npm ci`/`npm install` in a worktree **when the dependency cache already has this lockfile** |
| `block-handoff-clobber` | writing another session's `handoff/<uuid>.md` |
| `protect-config` | writing (file tools **or** shell: `>`, `tee`, `sed -i`, `cp`/`mv` onto, `rm`, `chmod`, `truncate`, `find -delete`, `git rm`) an **existing** lint/tsconfig/test/gitleaks/commitlint config, `.gitignore`, or a git hook in `.husky/` or `.git/hooks/`; **any** agent write to `kit.conf`, `~/.claude/kit/`, every `.claude/settings*.json` (user and project), the plugin copy (names compared case-insensitively; also `rm -rf ~/.claude`, `cp x ~/.claude/kit/`, `exec 3>file`; an unparseable command that mentions these is denied) |

Three session hooks never block anything (they always exit 0): `handoff-session-start` shows a menu of other sessions' handoff files (never their content), `handoff-precompact` reminds the agent to flush its handoff before compaction, and `memory-index` can add your `kit memory` index to Claude context, only when you opt in with `KIT_MEMORY_INJECT=1`.

Two helpers act after a tool call: `post-worktree-deps` (clones dependencies into a new worktree) and `post-merge-auto-cleanup` (sweeps merged worktrees after `gh pr merge`); both only touch repos owned by an org you list in `KIT_TRUSTED_ORGS`, which is empty by default, so they do nothing until you opt in.

**Turn one off (by hand, outside Claude Code):** list it in `~/.claude/kit/kit.conf` (`KIT_DISABLED_HOOKS=block-stash-pop,block-pkill-pattern`) or export it in your shell profile. Hooks honour it at runtime, and `install.sh` leaves them out of `settings.json` (and removes them on re-install). `protect-config` ignores a disable list that comes from `kit.conf`; only the environment can switch it off.

**Agents cannot turn the guards off.** `protect-config` also denies an agent's writes (file tools, `>`/`>>`/`tee`/`cp`/`mv`/`sed -i`/`rm`...) to `kit.conf`, `~/.claude/kit/`, every `.claude/settings*.json` and the installed plugin copy. You edit those files yourself, outside Claude Code. `kit.conf` is parsed as data (never executed), so a hostile line cannot run code.

## Use

```bash
kit new my-app feat/login      # a task = a worktree (repo name = a directory below KIT_PROJECTS_DIR)
kit sessions                   # who else is working right now
kit clean --dry-run            # what a sweep would remove; nothing changes
kit clean                      # remove merged + clean worktrees
kit sweep 123                  # blast-radius report for PR 123 (needs a graphify graph)
kit doctor                     # is everything wired, does every guard fire
kit stats                      # what the guards blocked this week
```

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

Every denial appends one line (time, hook, a fixed reason, the project folder name, never the command or its arguments) to `$KIT_STATE_DIR/denials.log`; `kit stats` and `kit doctor` read it. The individual tools (`new-task-worktree.sh`, `workspace-hygiene.sh`, ...) are in `bin/` if you prefer them directly.

The 0.2 commands below are all opt-in: nothing runs until you call it. Every command that touches GitHub supports `DRY_RUN=1` / `--dry-run`, and anything that uses `claude -p` (`encode-lesson`, `skill-comply`, the AI review workflow) is review-only: it writes candidates or comments for a human and never applies anything.

After `gh pr merge` (trusted orgs only) the `post-merge-auto-cleanup` hook sweeps that repo's merged worktrees in the background. For a scheduled sweep run `workspace-hygiene.sh` from cron or launchd (single-instance, safe to overlap). `DRY_RUN=1` or `--dry-run` previews any sweep.

## Commands added in 0.2

`kit help` lists them (any `bin/kit-<name>` file is a command). Details in [docs/tools/](docs/tools/).

| Pack | Command | Does |
|---|---|---|
| Merge and CI safety ([docs](docs/tools/merge-safety.md)) | `kit merge-gate <pr> <sha>` | merge only when the pinned head has real, green, required checks (zero checks is never green) |
| | `kit pin-actions --check\|--fix` | pin GitHub Actions to commit SHAs |
| | `kit dead-gate-detect` | find gates and hooks that can never fail or were never wired |
| | `kit host-lock <cmd>` | one heavy test suite at a time on a machine |
| PR flow ([docs](docs/tools/pr-flow.md)) | `kit changelog-assemble` | assemble CHANGELOG.md from one-line fragments (no PR conflicts) |
| | `kit relabel-after-review` | re-apply the review label after a clean review of the current head |
| | `kit safe-to-admin-merge` | refuse an admin merge past a failed or never-run security check |
| | `kit gate-guard` | re-enable and flag disabled, never-run or stale CI gates |
| | `kit merge-train`, `kit drain` | ordered queue and the merge loop, through `kit merge-gate` |
| PR quality CI ([ai-review](docs/ci/ai-review.md), [pr-quality](docs/ci/pr-quality.md)) | reusable workflows | AI review with your own API key (fail-closed, fork-safe); PR body, slop baseline and capability ratchet checks |
| Delivery playbooks ([team way](docs/team-way.md), [merge queue](docs/ci/merge-queue.md), [verification lessons](docs/verification-lessons.md), [public repo checklist](docs/public-repo-checklist.md)) | docs + `ci/templates/ci-quick-lane.yml` + `lib/templates/CLAUDE.snippet.md` | controller / builders / reviewer / verifiers, batched queue with a quick PR lane, failing-first tests, review stamps on the exact head, "a hook block means stop", public-repo hygiene |
| Supply chain ([docs](docs/tools/supply-chain.md)) | `kit fleet-dep-audit` | audit every lockfile (npm, pnpm, yarn, bun) under some folders, OSV fix paths |
| | `kit scan-lockfile`, `kit check-provenance` | scan what is deployed, not a stale checkout; vendored-code provenance gate |
| Session ([docs](docs/tools/session.md)) | `kit handoff` | per-session handoff files and a SessionStart menu |
| | `kit loop-watchdog`, `kit hung-job-guard` | restart cap, progress check, stop file; kill jobs that outlive their ceiling |
| Memory ([docs](docs/memory.md)) | `kit memory init\|add\|recall\|lint` | plain-markdown lessons with an index that stays small |
| | `kit encode-lesson`, `kit check-originality` | draft a candidate check from a lesson; find near-duplicate notes |
| Extras ([docs](docs/tools/extras.md)) | `kit skill-comply`, `kit restore-drill`, `kit statusline` | measure rule compliance; prove a restore works (not configured = exit 3); a status line |
| | `kit rules-report` | what your rules files cost per session, text loaded twice, dead paths, shouting (read-only) |

## Configuration

One file, `kit.conf`: projects dir, worktree dir, trusted GitHub orgs, dependency cache, free-space floor, disabled hooks, root parking (opt in), `KIT_NOTIFY_CMD` (alerts print to stdout until you set it), `KIT_MEMORY_DIR`, and `KIT_RESTORE_DRILL_CMD`. See [docs/configuration.md](docs/configuration.md).

## What is inside

| Area | Contents | Docs |
|---|---|---|
| `bin/` | `kit`, `new-task-worktree`, `wt-deps`, `worktree-cleanup`, `workspace-hygiene`, `sessions-live`, `blast-radius`, `notify-macos`, and the `kit-<name>` commands above | [docs/tools/](docs/tools/) |
| `hooks/` | 9 PreToolUse guards, 2 PostToolUse helpers, 3 session hooks | [docs/tools/hooks.md](docs/tools/hooks.md) |
| `ci/`, `.github/workflows/` | scripts and reusable workflows for AI review and PR quality | [docs/ci/](docs/ci/) |
| `skills/` | 15 skills, below | [docs/tools/skills.md](docs/tools/skills.md) |
| `tests/` | plain-bash suite: `bash tests/run.sh` | [CONTRIBUTING.md](CONTRIBUTING.md) |

| Skill | For |
|---|---|
| `agent-self-evaluation` | a gate checklist before claiming "done" |
| `blast-radius` | sweep every place a change touches |
| `benchmark-vet` | vet a number before you quote it |
| `babysit-prs` | drive PRs to merged |
| `correct` | turn a correction into a guard, not a note |
| `rules-check` | clean up your own CLAUDE.md, skills, commands and agents: duplicates, stale facts, shouting |
| `audit-from-source` | audit a codebase against the failure modes in any article, video or post |
| `ecosystem-research` | mine real production failures for a domain before you build |
| `session-mining` | find automation opportunities in your past sessions |
| `neon-audit` (+ script) | find why a Neon Postgres bill is high |
| `neon-postgres-ops` | Neon traps checklist (pooling, test resets, retries, backups) |
| `railway-ops` | Railway deploy traps checklist |
| `cloudflare-workers-ops` | Cloudflare Workers traps: secrets, bindings, Prisma/Hyperdrive, crons, "green deploy, broken prod" |
| `vercel-ops` | Vercel traps: environments, deploy quota, aliases, verification after deploy |
| `arabic-rtl-ui` | RTL and Arabic UI traps: bidi, letter-spacing, digits, gradient text clipping |

## Recommended companions

Third-party skill packs that pair well with the kit (linked, not bundled; check each licence):

- [impeccable](https://github.com/pbakaus/impeccable): design critique, polish and audit skills for front ends
- [superpowers](https://github.com/obra/superpowers): plan, TDD, debugging and review workflow skills
- [hyperframes](https://github.com/heygen-com/hyperframes): HTML-to-video composition and rendering skills
- [obsidian-skills](https://github.com/obsidianmd/obsidian-skills): skills for working with an Obsidian vault
- [agent-skills](https://github.com/vercel-labs/agent-skills): Vercel's React, React Native and web-design skills
- [knowledge-work-plugins](https://github.com/anthropics/knowledge-work-plugins): Anthropic's plugins for sales, marketing, support and operations
- [graphify](https://github.com/Graphify-Labs/graphify): turns a codebase or docs into a queryable knowledge graph (used optionally by `blast-radius.sh`)
- [brag](https://github.com/latent-spaces/brag): turn a project into a short launch video

## Safety

The reapers never override git's own safety check, never delete a dirty, new or unmerged worktree, never delete a non-empty directory they cannot prove is theirs, and treat "GitHub could not be asked" as "keep". See [SECURITY.md](SECURITY.md). Third-party licence notices: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## License

MIT, see [LICENSE](LICENSE).

Want your codebase audited? → mypovonai-audit (npm)
