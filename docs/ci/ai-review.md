# AI review (reusable workflow)

This optional workflow reviews pull request diffs with Claude in CI. It sends the selected diff to Anthropic using the caller's `ANTHROPIC_API_KEY`. The reviewer has no tools; it may post findings, but it never pushes fixes. Review runs from the trusted base branch and fetches PR commits as data, never as executable code.

## Configure a caller

Pin both references to the same verified release tag or, preferably, an immutable commit SHA. The placeholders below are intentional; replace them with a published ref before use.

```yaml
name: AI review
on:
  pull_request_target:
    types: [opened, reopened, ready_for_review, labeled, edited]
  merge_group:
permissions:
  contents: read
  pull-requests: write
  issues: write
  statuses: read
jobs:
  review:
    if: >-
      github.event_name == 'merge_group' ||
      (github.event.pull_request.draft == false &&
      (github.event.action != 'labeled' || github.event.label.name == 're-review' || github.event.pull_request.head.repo.full_name != github.repository) &&
      (github.event.action != 'edited' || github.event.changes.base != null))
    uses: voidengineer-911/mypovonai-claude-kit/.github/workflows/ai-review.yml@YOUR_PINNED_KIT_REF
    with:
      kit-ref: YOUR_PINNED_KIT_REF
      stamp-creators: maintainer-login
    secrets:
      ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }}
```

In branch protection, require all three checks: `review / AI review classify`, `review / AI review` and `review / AI review fork gate` (GitHub prefixes each with the caller's job name). A fork PR skips the first two and a same-repository PR skips the third, and GitHub counts a skipped required check as passed, so leaving one out leaves a way around the review.

**Keep the `if:` on the caller job.** When the caller job is skipped, the three checks are never created and stay pending. A filter inside the called workflow would skip them instead, and any label or draft could turn an unreviewed head green.

## Review once, again only on request

The caller does **not** list `synchronize`, so a push to an open PR does not start another paid review. A review runs when a PR is opened or marked ready, when its base branch changes, and when someone adds the `re-review` label (the workflow removes the label when it starts, so it can be asked for again on the next head). Reviewing on every push costs money and re-posts the same findings.

- A new head stays pending until `re-review` is added: that is fail-closed on purpose. Push the final version, then ask once.
- Drafts are not reviewed. If a workflow marks a PR ready or changes its base branch with `GITHUB_TOKEN`, GitHub starts no run for it, so add `re-review` yourself.
- In a merge queue all three checks are skipped and count as passed: every PR had to pass them to enter the queue.
- A repo that wants a review on every push can add `synchronize` back to `types`. Nothing else changes.

## What passes

- Ordinary same-repository PRs: only a narrow set of documentation paths can skip review. New tests, agent instructions, workflow prompts, and deleted or unknown paths are not exempt.
- Fork PRs and diffs of 400 KB or more: automated review is not run. A maintainer listed in `stamp-creators` can record a successful `kit/review` GitHub commit status on the exact reviewed head instead. On a fork, a label event can rerun the check, but the label itself is never proof of approval. If nobody is allowlisted, the gate stays closed.
- Any missing key or unreadable review is blocking by default. Setting `fail-closed: false` makes the AI verdict advisory; an error or skipped review never adds the `ai-review-passed` label. Treat labels as display only; require the actual check in branch protection.

Core files: `ci/ai-review/risky-paths.mjs`, `review.mjs`, `size-stamp.mjs`, and `prompt.md`.
