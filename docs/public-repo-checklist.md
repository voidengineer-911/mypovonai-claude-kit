# Public repo checklist

Before a repo goes public, and on every PR after:

- [ ] **No secrets.** A secret scanner (gitleaks, secretlint, trufflehog) runs on every commit and in CI. Secrets live only in the platform's secret store. A leaked key is rotated, not deleted from history.
- [ ] **No personal paths.** Nothing like `/home/<name>/...` or a Windows user folder in code, docs, tests or fixtures. `tests/docs.test.sh` in this kit shows a grep that enforces it.
- [ ] **No client data.** No customer names, emails, order data, screenshots or logs from real clients. Use invented fixtures.
- [ ] **No agent logs or transcripts** in the repo. They carry paths, keys and private context.
- [ ] **Pin the CI runner image.** `runs-on: ubuntu-24.04`, not `ubuntu-latest`: an image bump can break a suite on a day nobody changed anything.
- [ ] **Keep workflows portable.** Shell steps must work with both GNU and BSD tools if contributors use macOS.
- [ ] **Fork PRs need approval** before workflows run (repo setting "Require approval for all outside collaborators").
- [ ] **`pull_request_target` runs base code only.** It has secrets and a write token, so it must never check out or execute the PR's code. If you must read PR content, fetch it as data and never `run:` it. Same for `workflow_run`.
- [ ] **Least privilege.** A top-level `permissions: contents: read`, widened per job.
- [ ] **No self-hosted runners on a public repo.** A fork PR can run code on your machine. Use hosted runners.
- [ ] **Pin third-party actions** to a commit SHA (`kit pin-actions --check`).
- [ ] **Branch protection or a ruleset** on the default branch: PR only, no force push, required checks that really report.
- [ ] **A licence file** and a SECURITY.md with a contact.

Related: [pr-quality](ci/pr-quality.md), [ai-review](ci/ai-review.md), [supply-chain](tools/supply-chain.md).
