# Contributing

Thanks for helping. The kit is small on purpose: plain bash 3.2 (the macOS default) and python3 for JSON and tokenising, no build step.

## Ground rules

- **A change to a guard needs a test that fails without it.** Every hook has a "blocks the bad command, allows the good one" case in `tests/hooks.test.sh`. A guard that has never been seen failing is a dead gate.
- **The reapers stay conservative.** Nothing that removes files may use an override flag, may treat "could not ask GitHub" as "merged", or may delete a dirty, new or unmerged worktree. `tests/wt-safety.test.sh` pins this.
- **No new hard-coded paths, orgs or company names.** Configuration goes through `kit.conf` and `lib/kit-config.sh`.
- **Bash guards parse through `lib/kitcmd.py`** (newlines, subshells, env prefixes, absolute paths). Do not add a second hand-rolled tokenizer.
- **Hooks fail open** on payloads they cannot parse, and never block on what they cannot see.
- bash 3.2 compatible (no `mapfile`, no associative arrays; use `${arr[@]+"${arr[@]}"}` for possibly-empty arrays under `set -u`).

## Run the checks

```bash
bash tests/run.sh                       # whole suite, uses throwaway HOME and temp repos
shellcheck install.sh uninstall.sh bin/*.sh lib/*.sh hooks/*.sh tests/*.sh
gitleaks detect --no-banner             # if installed
```

Tests never touch your real `~/.claude`: `tests/lib.sh` points `HOME` at a temp directory and refuses to continue otherwise. Test the installer yourself the same way: `HOME="$(mktemp -d)" ./install.sh`.

## Pull requests

- One topic per PR, small diffs, a clear description of the failure it prevents.
- Use `git add <paths>`, not `git add -A`.
- Update the matching page in `docs/` in the same PR.
- Open an issue first for new tools or new hooks; every hook is a policy and not everyone shares yours.

Because `protect-config` denies agent writes to any file named `kit.conf` (including the template in this repo), edit `kit.conf` by hand, not through an agent.

## Adding a hook

1. Put it in `hooks/<name>.sh` with a `# claude-hook: PreToolUse` (or `PostToolUse`) line, and source `lib/hook-gate.sh` right after `set -uo pipefail` so `KIT_DISABLED_HOOKS` works. Give it a fixed denial-log reason in the `case` in `lib/hook-gate.sh`.
2. Register it in `hooks/hooks.json` (plugin) and in the `WIRING` table in `install.sh`; `tests/kit.test.sh` checks the two agree. `uninstall.sh` removes every entry under the kit's hooks directory, so it needs nothing.
3. Add a synthetic bad/good pair to `cmd_doctor` in `bin/kit` (and the name to `HOOKS_PRE` / `HOOKS_POST`).
4. Add cases to `tests/hooks.test.sh`, a row to `docs/tools/hooks.md` and the README guard table, and update the hook counts in README, `plugin.json` and `marketplace.json` (`tests/kit.test.sh` checks them).
