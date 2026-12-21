---
name: babysit-prs
description: Use when asked to merge open PRs, watch a PR until merged, "make all the open PRs merge", or babysit CI to green: any task where PRs must be driven to a merged state without the user re-prompting.
---

# Babysit PRs to Merge

## Overview
Drive every named open PR to `merged` (or an explicit blocked-report) in one standing loop. The loop must survive Monitor timeouts: the documented failure mode is a Monitor silently dying (`[Monitor timed out - re-arm if needed.]`) while a PR sat blocked, so the babysit stopped without anyone noticing.

## Loop
1. **Enumerate**: `gh pr list -R <owner/repo> --state open --json number,title,mergeable,statusCheckRollup`.
2. **Triage each PR** into: `green` (merge now), `pending` (checks running), `fixable` (failing check with a code cause), `blocked` (conflict, review required, or a third-party/environment failure only a human can resolve).
3. **Merge greens** through the checks, never around them. Respect the repo's merge method. Never merge past a failing security check.
4. **Fix fixables** in their OWN worktree (`new-task-worktree.sh`), never in the root checkout.
5. **Watch pendings** with Monitor. **On any Monitor timeout, re-arm it immediately**: a timeout is a scheduling event, not a completion. The loop ends only when every PR is merged or reported blocked.
6. **Report blockeds** once, with the unblock condition, then keep watching the rest.
7. **After the last merge**: run `worktree-cleanup.sh` (or let the post-merge hook do it).

## Rules
- If several agents or sessions can act on the same PR, claim it first (a lock file, a PR label or a comment) and release it when it merges or you report it blocked, so two responders never fight over one PR.
- Re-check `mergeable` and `statusCheckRollup` after every merge: a merge to main can invalidate sibling PRs (rebase or conflict cascade).
- Post-merge deploy health checks can fire false alerts inside the deploy window. Wait out the window before alarming.
- Never push to, rebase or update-branch a PR that is already in the merge queue: it leaves the queue and the group rebuilds. If main is red, only the fix for main merges until it is green.
- Never admin-merge past a failing security check.
- An AI reviewer that re-posts identical findings on every push is a loop trap: resolve conversations once, do not re-fix fixed findings.

## Red flags: you are about to fail
- A Monitor timed out and you moved on: re-arm it now.
- "I'll check back later" with no Monitor or wakeup armed: arm one now.
- Considering `--admin` because a check is red: stop; fix or report.
