# PR quality (reusable workflow)

Three guards, run from the BASE branch so a PR cannot edit its own judge; the PR is checked out as data under `pr/`.

```yaml
# .github/workflows/pr-quality.yml in YOUR repo
name: PR quality
on:
  pull_request_target:
    types: [opened, synchronize, reopened, edited, ready_for_review]
jobs:
  quality:
    uses: voidengineer-911/mypovonai-claude-kit/.github/workflows/pr-quality.yml@YOUR_PINNED_KIT_REF
    with:
      kit-ref: YOUR_PINNED_KIT_REF
```

| Job | Script | Rule |
|---|---|---|
| PR body sections | `pr-body-check.mjs` | `## Verified`, `## Not verified`, `## Risk if wrong` with real content; no hedge words ("should work", "probably"); a `fix` PR also needs `## Mutation check` (what you broke to prove the new test fails on the old code) and a changed test file; closing a `review-finding` issue needs `- [x] Test:` and `- [x] Guard:` lines |
| Slop baseline | `slop-guard.mjs` | six rules (`no-any`, `no-console`, `todo-no-issue`, `emoji-copy`, `duplicate-helper`, `unused-export`) with a baseline that can only SHRINK: a PR fails when it adds a violation, and also when it fixes one but leaves it in the baseline. Inline escape: `pq-allow(rule): reason` |
| Capability baselines | `capability-ratchet.mjs` | `capabilities/baselines/*.json` (`{"ids":[...]}`) may only shrink |

Configure with `.pr-quality.json` on the base branch: `{ "roots": ["apps","packages"], "locales": ["<dir>"], "baseline": ".pr-quality-baseline.json", "bodyCheckStrictFrom": "2026-12-31" }`. Before `bodyCheckStrictFrom` the body check only warns, so adopting it does not turn every open PR red. Create the baseline once with `node ci/pr-quality/slop-guard.mjs --update --init`, review it, commit it. `--list` prints every current violation. Add a `.github/PULL_REQUEST_TEMPLATE.md` with the three sections.
