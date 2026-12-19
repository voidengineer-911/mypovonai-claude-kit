# AI review (reusable workflow)

This optional workflow reviews pull request diffs with Claude in CI. It sends the selected diff to Anthropic using the caller's `ANTHROPIC_API_KEY`. The reviewer has no tools; it may post findings, but it never pushes fixes. Review runs from the trusted base branch and fetches PR commits as data, never as executable code.

## Configure a caller

Pin both references to the same verified release tag or, preferably, an immutable commit SHA. The placeholders below are intentional; replace them with a published ref before use.

```yaml
name: AI review
on:
  pull_request_target:
    types: [opened, synchronize, reopened, ready_for_review, labeled]
jobs:
  review:
    uses: voidengineer-911/mypovonai-claude-kit/.github/workflows/ai-review.yml@YOUR_PINNED_KIT_REF
    with:
      kit-ref: YOUR_PINNED_KIT_REF
      stamp-creators: maintainer-login
    secrets:
      ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }}
```

## What passes

- Ordinary same-repository PRs: only a narrow set of documentation paths can skip review. New tests, agent instructions, workflow prompts, and deleted or unknown paths are not exempt.
- Fork PRs and diffs of 400 KB or more: automated review is not run. A maintainer listed in `stamp-creators` can record a successful `kit/review` GitHub commit status on the exact reviewed head instead. On a fork, a label event can rerun the check, but the label itself is never proof of approval. If nobody is allowlisted, the gate stays closed.
- Any missing key or unreadable review is blocking by default. Setting `fail-closed: false` makes the AI verdict advisory; an error or skipped review never adds the `ai-review-passed` label. Treat labels as display only; require the actual check in branch protection.

Core files: `ci/ai-review/risky-paths.mjs`, `review.mjs`, `size-stamp.mjs`, and `prompt.md`.
