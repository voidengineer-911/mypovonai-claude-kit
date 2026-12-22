# AI review (reusable workflow)

This optional workflow reviews pull request diffs with Claude in CI. It sends the selected diff to Anthropic using the caller's `ANTHROPIC_API_KEY`. The reviewer has no tools; it may post findings, but it never pushes fixes. Review runs from the trusted base branch and fetches PR commits as data, never as executable code.

## Configure a caller

Pin both references to the same verified release tag or, preferably, an immutable commit SHA. The placeholders below are intentional; replace them with a published ref before use.

```yaml
name: AI review
on:
  pull_request_target:
    types: [opened, reopened, ready_for_review, labeled]
jobs:
  review:
    if: github.event.action != 'labeled' || github.event.label.name == 're-review' || github.event.pull_request.head.repo.full_name != github.repository
    uses: voidengineer-911/mypovonai-claude-kit/.github/workflows/ai-review.yml@YOUR_PINNED_KIT_REF
    with:
      kit-ref: YOUR_PINNED_KIT_REF
      stamp-creators: maintainer-login
    secrets:
      ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }}
```

## Review once, again only on request

The caller above does **not** list `synchronize`, so a push to an open PR does not start another paid review. A review runs when the PR is opened or marked ready, and again when someone adds the `re-review` label (the workflow removes the label when it starts, so it can be asked for again on the next head). Reviewing on every push costs money, re-posts the same findings and turns the reviewer into a loop trap.

- A new head has no review until `re-review` is added. Require both `review / AI review classify` and `review / AI review` in branch protection (GitHub prefixes them with the caller's job name), and the PR stays pending on the new head: that is fail-closed on purpose. Ask for the re-review when the change is risky (money, auth, data, infra); otherwise let a human or the stamp flow ([team-way](../team-way.md#review-and-stamps)) decide.
- Keep the `if:` line on the caller job. GitHub counts a skipped required check as passed, so a filter inside the called workflow would let any label turn the check green on a head nobody reviewed. When the caller job is skipped, the inner checks are never created and stay pending. Without the line, every label starts a paid review.
- A repo that wants a review on every push can add `synchronize` back to `types`. Nothing else changes.

## What passes

- Ordinary same-repository PRs: only a narrow set of documentation paths can skip review. New tests, agent instructions, workflow prompts, and deleted or unknown paths are not exempt.
- Fork PRs and diffs of 400 KB or more: automated review is not run. A maintainer listed in `stamp-creators` can record a successful `kit/review` GitHub commit status on the exact reviewed head instead. On a fork, a label event can rerun the check, but the label itself is never proof of approval. If nobody is allowlisted, the gate stays closed.
- Any missing key or unreadable review is blocking by default. Setting `fail-closed: false` makes the AI verdict advisory; an error or skipped review never adds the `ai-review-passed` label. Treat labels as display only; require the actual check in branch protection.

Core files: `ci/ai-review/risky-paths.mjs`, `review.mjs`, `size-stamp.mjs`, and `prompt.md`.
