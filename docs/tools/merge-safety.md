# Merge and CI safety

Four commands that stop the "it merged with nothing checked" class. All are plain bash + python3; `gh` is needed by the first two.

## kit merge-gate

```bash
kit merge-gate <pr> <expected-head-sha> [--repo OWNER/NAME] [--workflows DIR] [--polls 3] [--interval 30] [--max-wait-min 180] [--method squash] [--dry-run]
```

The one way to merge a PR. It refuses unless, on N consecutive polls: the head is exactly the sha you reviewed (the final `gh pr merge` is pinned to it with `--match-head-commit`); the PR is `MERGEABLE`; at least one check exists (**zero checks is never green**: `gh pr merge` merges happily when nothing has reported yet); every check is completed and not failing (the latest run of each name counts); every **required** check is an explicit `SUCCESS`. The required list is derived from the repo's `.github/workflows` (a job that runs on every `pull_request`, with no path filter and no job-level `if`), so it cannot drift from the workflows. A repo with no PR workflow has no required list, and the gate refuses.

Exit: 0 merged (or a dry run would) | 1 refused (head moved, failing or cancelled check, conflict) | 2 gave up waiting or cannot judge | 64 usage.

## kit pin-actions

```bash
kit pin-actions --check [--repo DIR]     # CI gate; exit 1 on a mutable ref, rewrites nothing
kit pin-actions --fix   [--repo DIR]     # `uses: o/r@v4` -> `uses: o/r@<sha> # v4` (needs gh)
```

A tag such as `actions/checkout@v4` is a pointer its owner can repoint; a 40-hex sha cannot be. An unresolvable ref exits 2 and is named; the tool never reports success over what it skipped. `--include-nested` also scans template and fixture workflow folders; `.pin-actions-ignore` lists globs to skip. The kit's own CI runs `--check` on itself.

## kit dead-gate-detect

```bash
kit dead-gate-detect [--dir DIR]... [--settings FILE]... [--ignore "tool tool"]
```

Finds gates that went quiet instead of failing: a `command -v tool || exit 0` guard on a tool that is not installed; a script that declares `# claude-hook: Event` but no settings file registers it; a PreToolUse hook with no `exit 2`; a CI step that looks like a gate but ends `|| true` or carries `continue-on-error: true`. Scanning nothing is exit 2, never a pass.

## kit host-lock

```bash
kit host-lock <command...>
```

Runs a heavy command (a full test suite) while holding a host-wide lock, so only one runs at a time. It queues and never skips; re-entrant (a hook that takes the same lock as its parent does not wait on itself); a dead owner never wedges the queue (the lock is a directory holding a pid). `KIT_HOST_LOCK_MAX_WAIT_S` (default 3600): after that it exits 75 instead of running unlocked.

See also [batched merge queue and quick PR lane](../ci/merge-queue.md): the gate refuses zero checks, the queue batches the rest.
