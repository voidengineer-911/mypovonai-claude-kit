# Verification lessons

Each lesson is symptom, cause, guard. A green result is not evidence until it can fail.

## A suite that is green for the wrong reason
- **Symptom:** CI is green, the bug ships.
- **Cause:** the new test never failed. It asserted nothing, exercised a mock, or was never collected.
- **Guard:** failing-first. Run the new test against the old code and show the red run (or break the fix on purpose and show it fail). For a `fix` PR the body check already asks for a `## Mutation check`.

## Changed tests that did not run
- **Symptom:** a PR changes `foo.test.ts`, CI is green, the file was filtered out by a glob, a shard list or a skip.
- **Cause:** a skipped test exits 0, and so does "no test files found" when the runner is told to pass with no tests.
- **Guard:** a CI step compares the changed test paths in the diff with the runner's JSON report and fails when a changed test file was not collected or was skipped. "Skipped" is not "passed".

## A guard that passes without testing anything
- **Symptom:** a lint, scan or gate is green on every PR for months.
- **Cause:** an empty file list, a wrong path, a flag that turns the check off, an exit code swallowed by a pipe.
- **Guard:** every guard ships with a fixture that must make it fail. Zero checks is never green.

## Tests on a look-alike runtime
- **Symptom:** passes locally and in CI, fails on the platform.
- **Cause:** the suite ran on Node, jsdom or a fake database; production runs on a different runtime (edge workers, a real database engine).
- **Guard:** run the suite on the production runtime with the real binding. Mark look-alike tests as advisory.

## Show the error before guessing the fix
- **Symptom:** three fixes in a row that each "should" work.
- **Cause:** the real error was never printed.
- **Guard:** read the failing log and the server answer first. A budget or timing test needs headroom; a test that is flaky only in the queue is a finding, not noise to retry away.

## Local green measures the working tree, not the pushed commit
- **Guard:** push early as a draft and read CI on the exact sha. Do not run the heavy suites on the laptop.

## Merged and green is not deployed
- **Guard:** after every deploy read the live system back: the running commit equals the main tip, response headers, scheduled jobs, every host class (custom domain and platform subdomain). Report what you could not verify.

## Review loops
- **Symptom:** an AI reviewer re-posts the same findings on every push.
- **Guard:** review once at ready, again only on a `re-review` label ([ai-review](ci/ai-review.md)). Resolve a conversation once; do not re-fix a fixed finding.

## Red-by-design checks
- **Symptom:** a "label required" or "quality" check is red on most PRs and gets ignored.
- **Guard:** a gate that waits on a human reports pending or neutral, not failure. A red check must always mean "broken".

## Flaky shards
- **Guard:** detect a test that is red then green on the same head, quarantine it with an owner and an expiry, and fix it. Do not retry in a loop.

## Generated files in PRs
- **Symptom:** merge conflicts in a generated schema or lockfile.
- **Guard:** generate it in CI or after merge, never by hand in a PR; one dependency-bump PR at a time.
