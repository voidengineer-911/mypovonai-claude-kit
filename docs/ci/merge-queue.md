# Batched merge queue and a quick PR lane

Two ideas that make a repo with many parallel PRs (humans or agents) merge fast without merging blind:

1. **Batch the queue.** The merge queue builds several PRs together instead of one per run.
2. **Split the CI into lanes.** A PR runs only the quick lane. The slow lanes run once, in the queue.

## Queue settings (GitHub ruleset "Require merge queue")

| Knob | Suggested | Why |
|---|---|---|
| Minimum group size | 3 | one queue run proves three PRs together |
| Maximum group size | 5 | a red group is cheap to bisect |
| Wait time to meet the minimum | 5 minutes | **a lone PR must not sit for an hour**: after the wait it merges alone |
| Merge method | squash | one commit per PR on main |

Measure before you tune: read the median queue run from `gh run list --workflow <name> --event merge_group --json createdAt,updatedAt` and keep a note of it.

**ETA** for a backlog = `open PRs / maximum group size x median queue run`, plus time for red fixes. Say the ETA when someone asks "when is it merged"; do not guess.

## The two lanes

| Lane | Trigger | Runs |
|---|---|---|
| Quick (PR) | `pull_request` | lint, types, unit tests for the changed code, repo-wide guard tests, bundle size, secret scan |
| Slow (queue) | `merge_group` | end-to-end and browser suites, first-run journeys, tap-target and accessibility sweeps, anything that needs a full build |

Rules that keep the split safe:

- **The required check must still report on the PR.** If a required job only exists under `merge_group`, the PR shows it as pending and nothing can enter the queue. Keep at least one aggregate job (`ci-ok`) on both triggers.
- **A job that is skipped by a path filter still has to report.** A skipped required job counts as passing: use an always-run job that fails when the filtered job should have run and did not.
- **Never run the heavy suites on both triggers** unless you want to pay twice and slow the PR loop.
- **Zero checks is never green.** Merge only through a gate that refuses an empty check list (`kit merge-gate`).
- **Never push, rebase or update-branch a PR that is already in the queue.** It leaves the queue and loses its place; the group has to rebuild.
- **Red main stops the line.** Only the fix for main may merge until main is green again.

A starting template is in [`ci/templates/ci-quick-lane.yml`](../../ci/templates/ci-quick-lane.yml).

## Keep the batches full

A queue only helps if something is in it. With several builders the controller keeps stamped PRs flowing to the gate at once, red-fixers repair reds the moment they appear, and the reviewer picks up each change as soon as it is final. See [team-way.md](../team-way.md).

Related: [merge-safety](../tools/merge-safety.md), [ai-review](ai-review.md).
