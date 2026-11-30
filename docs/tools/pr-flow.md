# PR flow

All `gh`-based; `DRY_RUN=1` or `--dry-run` shows what would happen without changing anything on GitHub.

| Command | Does |
|---|---|
| `kit changelog-assemble [--check \| --release vX.Y.Z]` | unreleased changes are one-line files `changelog.d/<slug>.md`; `CHANGELOG.md`'s `## Unreleased` stays empty, so PRs never conflict on it. `--check` is the CI gate, `--release` folds the fragments into a version section and deletes them |
| `kit relabel-after-review --repo R [--workflow "AI review"] [--label ai-review-passed] PR` | re-applies the review label only after every review run on the CURRENT head finished with at least one success and no failure/cancelled/timed_out (a failed review is "completed" too); fails closed if the head moves |
| `kit safe-to-admin-merge <owner/repo> <pr>` | before any `gh pr merge --admin`: exit 1 when a SECURITY check (gitleaks, semgrep, codeql, audit...) failed or never ran, exit 2 for non-security failures (human OK needed), exit 0 when nothing failed. An empty run history is a finding, not a pass |
| `kit gate-guard --repo R [--owner O] [--stale-days 21]` | finds CI gate workflows that were disabled (and re-enables them, `--dry-run` only reports), never ran, or went stale, after asking whether they COULD have run (deleted file, manual-only trigger, idle repo are not stale) |
| `kit merge-train --repo R add\|after\|prio\|remove\|show\|run` | queues PRs in order; `run` picks the head, cancels CI on the PRs that are not next, labels conflicts `rebase-needed`, refuses duplicate migration numbers, and with `--merge` goes through `kit merge-gate` |
| `kit drain --repo R [--dir CHECKOUT] [--hold-risky] [--once]` | the merge loop for one repo: logs one state per PR, merges ready PRs through `kit merge-gate`; main CI must be green (`--main-workflow`), at most `--max-ahead` merges on top of the last green main; a stop file ends it |

`kit drain` depends on `kit merge-gate` (override with `KIT_DRAIN_GATE`). It never refreshes a branch (no update-branch, no rebase), runs one instance per repo, and does not retry a PR whose gate failed on the same head for 10 minutes.

State lives in `$KIT_STATE_DIR` (`merge-train/`, `drain/`, `gate-guard.log`). Alerts go through `KIT_NOTIFY_CMD`.
