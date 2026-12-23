<!-- Paste into your global or project CLAUDE.md (or AGENTS.md). Rules an agent needs to behave well next to the kit's hooks. -->
## Working with guard hooks
- If a hook blocks a command, **stop that step and report** what was blocked and why. Do not rephrase, split, wrap or script the command to get around it; carry on with the rest of the plan. The owner runs a hard-blocked command themselves.
- Change files with the Edit/Write tools, not with `sed -i`, inline Python or shell redirects.
- `git add` specific paths, never `-A` or `.`. Never `--no-verify`.

## Delivery
- One worktree per task; the repo root checkout stays on the default branch. Re-check the branch before each commit.
- Write the test first and show it fail without the change. A changed test file that CI did not run is not proof.
- Never push to, rebase or update-branch a PR that is in the merge queue. Red main stops the line.
- The reviewer is never the author. Every agent commit carries a session trailer so that can be checked.
- Review once at ready; ask again only with the `re-review` label.
- Anything waiting on the owner is asked at once; when they are away, queue it in one approvals file and keep going. Money out, irreversible sends and legal promises still wait.

## Public repos
- Never commit secrets, personal paths or client data. Pin the CI runner image.
