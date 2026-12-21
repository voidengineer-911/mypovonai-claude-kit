# Team way: controller, builders, reviewer, verifiers

A working pattern for one owner running several AI agents (or people) on one repo without them stepping on each other. Every rule has an enforcer or is marked "stated only".

## Roles

| Role | Does | Never |
|---|---|---|
| **Controller** (the main session) | turns the owner's answers into recorded decisions, keeps every builder busy, sends each stamped PR to the merge gate at once, asks the owner for anything that waits on them | writes feature code while builders are idle |
| **Builders** (cheaper model, several at once) | re-check the task against main first (it is often already done: close it with file and line), write a short plan, write a test that **fails without the change**, work in ONE worktree with ONE draft PR per group of fixes, read CI and fix their own reds | run the heavy suites on the laptop, push to a PR that is in the merge queue |
| **Reviewer** (one looping session) | reviews each new head once its CI is complete, appends a verdict per exact head sha | review its own work (the reviewer is never the author) |
| **Verifiers** | ONE browser verifier (browser selection is session-wide, two would fight over it); evidence verifiers prove "merged" rows on the live system with re-runnable read-only commands | change anything |

Width beats waiting: several builders, spare builders that fix other builders' reds, a reviewer that never idles. Keep the host load under a ceiling (a load average of about 15 on a laptop); past it, more agents make everything slower.

## Rules

- **Failing-first.** The test must fail without the change. Show the red run. See [verification-lessons](verification-lessons.md).
- **Group fixes.** Fix found problems in groups, one PR per group. One chain of checks per PR. Land PRs before launching more.
- **Open-PR cap.** Set a cap per repo (about 15) and enforce it where worktrees are created, so a flood of drafts cannot bury the queue. See the configuration note below.
- **Edit with the editor tools.** Agents change files with their Edit/Write tools, not with `sed -i` or inline Python. A shell one-liner that rewrites files cannot be proven safe by a command filter, so it trips the guard hooks.
- **A hook block means stop.** When a guard hook blocks a command: stop that step, report what was blocked and why, and carry on with the rest. Never rephrase, split or wrap the command to get past the hook. (Put [the snippet](../lib/templates/CLAUDE.snippet.md) in your agent instructions so every agent knows.)
- **Detached loops outlive sessions.** A background loop or watchdog must be registered with a stop file, and a restart-on-exit loop must check that it is making progress. See `kit loop-watchdog`.
- **Handoffs.** Every session keeps its own handoff file (goal, current state, done, in progress, left to do). A subagent writes its own file, never the controller's.
- **Ask at once.** Anything that waits on the owner is asked right away while they are present. When they are away, never block: queue the items in ONE approvals file (decision, default taken, cost if wrong) and keep executing. Hard safety lines (money out, irreversible sends, legal promises) still wait.
- **Status.** One status line each cycle (building, verifying, waiting on the owner); agents report at milestones, not per merge.

## Review and stamps

1. The reviewer writes one row per exact head: `repo  pr  head-sha  verdict  section  risky`.
2. A stamp script applies a stamp only for a non-risky APPROVE **and only if the PR head still equals the sha in the row**. A new push means a new review.
3. Money, auth, destructive migrations and visual changes are never auto-stamped: they wait for the owner's recorded word (quoted in a decision log), and then the stamp.
4. Every agent commit carries a session trailer (`Claude-Session: ...` or an author trailer) so "the reviewer is not the author" can be checked from history, not trusted.
5. The merge gate refuses zero checks and a head that differs from the reviewed one ([merge-safety](tools/merge-safety.md)).

## Merge flow

Batched queue, quick PR lane, AI review once: [ci/merge-queue.md](ci/merge-queue.md) and [ci/ai-review.md](ci/ai-review.md).

## Configuration note

`KIT_OPEN_PR_CAP` is not implemented in this release; until it is, enforce the cap with a one-line check in your own worktree wrapper: `gh pr list --state open --json number --jq length`.
