# AI review (reusable workflow)

An independent review of every PR except an all-safe one (markdown, `docs/`, newly added test files; a modified or deleted existing test IS reviewed, because some safety guards are test files). It runs `claude -p` in CI with **your own** API key (`ANTHROPIC_API_KEY` secret); nothing is sent anywhere else. It is review-only: findings are comments, it never pushes a fix.

Why it is safe to run on untrusted PRs: it runs from the BASE branch (`pull_request_target`), the PR is fetched as data (`git diff`), never checked out or executed, and the reviewer gets no tools. A PR that edits the gate cannot change how it is judged, and edits under `.github/` are always reviewed.

## Use it

```yaml
# .github/workflows/ai-review.yml in YOUR repo
name: AI review
on:
  pull_request_target:
    types: [opened, synchronize, reopened, ready_for_review]
jobs:
  review:
    uses: voidengineer-911/mypovonai-claude-kit/.github/workflows/ai-review.yml@v0.2.0
    with:
      kit-ref: v0.2.0            # the ci/ scripts are fetched at this ref: pin it
    secrets:
      ANTHROPIC_API_KEY: ${{ secrets.ANTHROPIC_API_KEY }}
```

Inputs: `fail-closed` (default true), `stamp-creators`, `model`, `claude-cli-version`. Pin the `uses:` to a commit sha for the strictest setting (`kit pin-actions`).

## Behaviour

- No criticals: the job labels the PR `ai-review-passed`. Criticals, no key, a CLI crash or malformed output: the check fails (fail closed: an unreviewed risky change must never be labelled). `fail-closed: false` makes it advisory.
- Every push strips `ai-review-passed`; a new review (or `kit relabel-after-review`) re-applies it for the new head. `ci/ai-review/label-fresh.mjs` accepts a label only if it was applied after the head commit.
- **Fork PRs** are never reviewed with secrets and never skipped. Every push strips the label and fails; a maintainer reviews the CURRENT head and adds the label, which counts only when it is newer than the head commit (a label from an older head is rejected).
- A diff of 400 KB or more is not bot-reviewed (a partial review would pass what it never read): it needs a commit status `kit/review` = success on the head from an account in `stamp-creators`, or a human label.

Residual risk: the head commit's committer date is chosen by the pusher, so a backdated commit can make an older label look newer. Prefer reviewing the diff yourself before labelling.

The scripts are `ci/ai-review/{risky-paths,size-stamp,label-fresh,review}.mjs` and `prompt.md`; each works on its own and is covered by `tests/ci-quality.test.sh`.
