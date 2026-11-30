---
name: cloudflare-workers-ops
description: Use when deploying, debugging or reviewing anything that runs on Cloudflare Workers - wrangler deploys, CI deploy pipelines, Workers Builds, OpenNext/Next.js on Workers, Prisma or Hyperdrive database access, Durable Objects, cron triggers, D1/R2, Workers AI, Hono sites - or when a deploy is "green" but production behaves differently.
---

# Cloudflare Workers operations

Workers is not Node and not a laptop. Most production failures here are silent: the deploy succeeds, the health route answers, and something else (a binding, a schedule, a secret, a cache, a database driver) is quietly gone. Every trap below is a failure that cost real debugging time. Each ends with a check that can fail.

## Traps

1. **A deploy silently wipes dashboard-only variables.**
   - Symptom: a feature that needs a key works until the next deploy, then fails with no deploy error.
   - Cause: a variable added in the dashboard with the default type "Text" is replaced by the `vars` block of the wrangler config on deploy. Text values also show in plaintext.
   - Fix: secrets are added as type Secret (encrypted, write-only, untouched by deploys). Non-secret settings live in the wrangler config `vars`. An existing Text variable can be switched to Secret in its edit dialog without retyping the value.
   - Verify: diff the dashboard Variables list against the config; every secret row shows "Value encrypted".

2. **Secrets read from `process.env` at module scope are `undefined` in production.**
   - Symptom: tests pass locally; in production auth accepts forged tokens, or the database client has no URL.
   - Cause: Workers has no Node environment populated with your secrets; bindings arrive on the per-request `env`. A `?? 'dev-fallback'` next to the read turns the missing secret into a public signing key.
   - Fix: read from `c.env.X` (or the `fetch(req, env)` argument) at call time, type the bindings, construct clients per request or lazily, and throw at boot/first request in production when a binding is missing or matches a dev-fallback prefix.
   - Verify: grep `process.env` on the request path (every hit is a finding); add a test that the guard throws with an empty env and production mode.

3. **Prisma needs an engine-less client on Workers; a driver adapter alone is not enough.**
   - Symptom: every query fails; an auth library reports a generic configuration error while the Worker log shows `[unenv] fs.readdir is not implemented` from the binary-target probe.
   - Cause: the default client loads the library engine, which probes the filesystem. Adding an adapter to that client still bundles the library engine.
   - Fix: a second generator with the engine-less provider and `runtime = "cloudflare"` for the Worker, the normal one for CLI/tests/seeds. Select the client by the parsed hostname of the database URL, not by `NODE_ENV`, and throw on Workers when the URL matches no known adapter. The `pg` adapter pulls a Cloudflare shim whose runtime entry may not ship and can break the bundler.
   - Verify: `wrangler tail --format json` shows the real error (the HTTP response never will). Grep the real bundle (the large server handler, not the tiny worker entry shim) and settle bundle questions with an A/B build.

4. **Tests prove the runtime and driver they ran on, not production's.**
   - Symptom: a large green suite over a feature that cannot work in production (a write path silently opens nothing).
   - Cause: tests ran on plain Node with one database adapter; production runs workerd with another adapter behind Hyperdrive.
   - Fix: name the runtime AND driver your coverage exercises before calling a feature covered; run one smoke path under `wrangler dev` with the production binding.
   - Verify: reproduce the failing query in the production-shaped runtime, then keep that case as a test.

5. **`/health` proves the code version, not triggers, bindings or routes.**
   - Symptom: the health route shows the new commit, but scheduled jobs never fire (or the deploy job is red and was read as noise).
   - Cause: cron weekday field is 1-7 with 1 = Sunday; `0` is rejected. One invalid cron makes the schedules update fail while the code upload succeeds.
   - Fix: write weekdays as names (SUN, MON...), pin them with a unit test over every cron string.
   - Verify: the deploy job is green AND health commit equals main tip AND the live schedules list (`GET .../workers/scripts/<name>/schedules`) equals the config AND one tick was observed.

6. **Next.js builds fine but is broken on workerd.**
   - Symptom: `next build` is green; deployed, every page 404s and sitemap/metadata routes 500.
   - Cause (three seen): the Node-runtime proxy convention is unsupported by OpenNext (use classic edge `middleware.ts`); empty `defineCloudflareConfig({})` gives prerendered output nowhere to be served from (set an `incrementalCache`; the static-assets cache needs no R2/KV for fully static sites); an i18n middleware matcher that also matches already-locale-prefixed paths.
   - Fix: configure the cache at scaffold time, use edge middleware, exclude locale segments from the matcher anchored to a segment boundary.
   - Verify: gate "done" on `opennextjs-cloudflare build` then `preview` returning 200 on every route. `preview` only serves the existing `.open-next/` output, so editing source and re-running `preview` shows a stale bundle that still returns 200 - always rebuild first.

7. **Filesystem reads work at build time and fail at request time.**
   - Symptom: 503 `[unenv] fs.readFile is not implemented` on a route whose unit tests all pass.
   - Cause: static generation can read files; the Worker has no filesystem.
   - Fix: generate a content map in a prebuild step and import it. Add `.open-next/**` to lint ignores or every tree that ran a build reports thousands of lint errors.
   - Verify: hit the route on `wrangler dev` against the built bundle, not `next dev`.

8. **A locally generated deploy config can silently drop production bindings.**
   - Symptom: after a manual deploy, the incremental cache and tag revalidation stop working; edits no longer appear.
   - Cause: a setup script that overwrites the wrangler/OpenNext configs emits a minimal config (no R2 bucket, no Durable Object classes) unless a repo variable/flag is exported; the committed config may also be stale versus what is live.
   - Fix: export the same flags CI uses; trust the live version over the committed file.
   - Verify: before deploying, `wrangler versions view <live-version> --name <worker>` lists live bindings; the generated config must reproduce them. Run the built bundle with `wrangler dev --local` first.

9. **Deploy via CI as code; a dashboard Git integration breaks on org moves and a missing secret makes every push a no-op.**
   - Symptom: pushes succeed, production never changes; or the dashboard build broke after a repo move.
   - Cause: dashboard integrations are OAuth-wired, not versioned. A repo outside the organization does not inherit organization-level deploy secrets, so a copied deploy workflow fails its preflight forever.
   - Fix: deploy from a workflow using `wrangler deploy` with an org-level token, or give each repo its own secrets; watch the first run of any newly added workflow to completion.
   - Verify: the first run is green AND the live version/commit changed.

10. **Three different API tokens get confused.**
    - Symptom: token "verifies active" yet `wrangler deploy` returns an authentication error.
    - Cause: a token scoped for custom hostnames (SSL/Zone) cannot edit Worker scripts; a monitoring token is read-only; a token's value is shown once.
    - Fix: deploy token needs Workers Scripts:Edit plus account read and routes/DNS as needed. Keep one purpose per token; roll a token if its value is lost.
    - Verify: call `/workers/scripts` with the token before wiring it into CI.

11. **CI install fails only on the runner (Node, npm and lockfile drift).**
    - Symptom: `npm ci` passes on a laptop and fails in CI or in Workers Builds with "Missing: pkg from lock file".
    - Cause: a lockfile regenerated on macOS records only darwin optional dependencies; Workers Builds runs a specific older npm than a local one; wrangler requires a recent Node and fails on an old runner image when unpinned.
    - Fix: regenerate the lockfile with the exact npm the builder uses (`npx -y npm@<ver> install`), bump `setup-node`, pin wrangler.
    - Verify: copy `package.json` + lockfile to a temp dir and run `npx -y npm@<ver> ci --ignore-scripts` with the builder's npm.

12. **Workers Builds configuration traps.**
    - Symptom: build starts but fails with "Missing entry-point", or public variables are empty in the bundle.
    - Cause: build-time variables must be set in the Build config (not runtime variables) because `NEXT_PUBLIC_*` values are inlined at build; non-production branches run the Version command, only the production branch runs Deploy; in a monorepo both need a `cd <app> &&` prefix.
    - Fix: set the three explicitly; a deploy hook URL (the URL is the credential) triggers a production build when the branch is protected.
    - Verify: load the live site headlessly and read network requests: API calls hit the new host with zero calls to the old one.

13. **Hardcoded host or per-app URL suffix drifts after a domain change.**
    - Symptom: one frontend fails CORS preflight to a dead API host, or calls become `/api/v1/api/v1/...`; deep links fall back to a default tenant.
    - Cause: a deploy workflow inlines an env value that other jobs read from the single variable; host-detection lists exist in both server and client code and only one was updated; a session-only tenant cookie dies on browser close.
    - Fix: one shared host list module for server and client; grep workflows and CI files for the old host, not only app code; give tenant cookies a real max-age.
    - Verify: `curl -i -X OPTIONS <api> -H 'Origin: <frontend>'` returns 2xx with the right allow-origin and credentials headers; sitemap, robots and canonical tags show the new domain.

14. **A host that answers from a laptop can be blocked from a Worker.**
    - Symptom: an outbound fetch returns 403 or times out only in production.
    - Cause: datacenter egress is treated differently by the remote site; no header fixes a WAF decision; a larger timeout only fails slower.
    - Fix: pick another source. To probe without a deploy cycle, make the URL an env secret override, read `wrangler tail`, then delete the override so the code default is not dead.
    - Verify: log URL plus status/error on failure (a fail-soft helper without that just returns an empty list).

15. **Config `account_id` beats the account environment variable.**
    - Symptom: a cross-account `wrangler delete` printed success but removed the wrong Worker.
    - Cause: inside a project directory the config's account wins over `CLOUDFLARE_ACCOUNT_ID`.
    - Fix: run cross-account delete/list commands from an empty directory with no wrangler config.
    - Verify: afterwards `deployments list` errors (not found) on the removed account and shows a recent entry on the kept one.

16. **Deploying a directory uploads gitignored secrets.**
    - Symptom: a dev-vars or env file is publicly fetchable for weeks while secret scanning is clean.
    - Cause: the deploy command uploaded the repository root; only the VCS and dependency folders are excluded. Gitignored files are invisible to history scanners.
    - Fix: deploy an allowlist (a staged directory of exactly the public files), never the root.
    - Verify: after deploy, curl the secret-file paths on the live host and expect 404; rotate anything that was exposed.

17. **Durable Object scheduled-task queues interleave at every await.**
    - Symptom: one task runs several times; flaky tests where a helper returns early.
    - Cause: single-threading protects synchronous code only; each outbound `await` lets the alarm or an RPC in. A test helper that runs due tasks races the DO's own alarm.
    - Fix: claim and lease rows in one synchronous step (select then set lease, no await between), honour leases when computing the next alarm; make the callable runner await the alarm's in-flight run. In tests use flags polled on each side's own timer, never a promise shared across DO contexts.
    - Verify: stubs with real delays reproduce it; mutation-check by breaking the guarded line and watching the test fail; re-run suites several times.

18. **A cancelled request never runs `finally` or timers.**
    - Symptom: 20 s 503s from some isolates only while a laptop hits healthy ones; later an array-buffer range error on every query.
    - Cause: the runtime cancels a request whose client disconnects, so leases held in `try/finally` leak and wedge the isolate; abandoned database clients also hold wasm heap that only an explicit disconnect frees.
    - Fix: bound per-isolate resources by age (abandon stale holders) AND disconnect what they own.
    - Verify: redeploy once (fresh isolates cure it = wedge confirmed); measure pool stats on a non-production Worker; local `wrangler dev` does not reproduce cancellation.

19. **Reasoning models on Workers AI can burn the whole token budget.**
    - Symptom: empty replies, a "broken tool" that was never reached.
    - Cause: output tokens equal the max cap because reasoning runs at maximum by default.
    - Fix: set the reasoning effort explicitly; never rely on the default.
    - Verify: in logs compare output tokens to the cap for empty replies.

20. **D1 behaves differently than assumed.**
    - Symptom: a plan demanding both parameter binding and `d1 execute` cannot be satisfied; a review claims missing foreign-key pragma.
    - Cause: `wrangler d1 execute` has no parameter binding; D1 applies foreign keys by default.
    - Fix: test binding against the local simulated database file; document the foreign-key default at the first `REFERENCES`.
    - Verify: run the real statement locally and check the constraint error.

21. **Hono JSX sites ship without a doctype and with silently blocked markup.**
    - Symptom: quirks-mode rendering flagged by Lighthouse; inline handlers do nothing; passkeys fail on localhost.
    - Cause: Hono JSX emits no doctype; strict CSP blocks inline `style=` and `on*=`; `wrangler dev` with a custom-domain route rewrites Host and Origin.
    - Fix: emit `<!doctype html>` in every `<html>` shell (use the `raw` helper); lock markup with a test grepping served HTML; use `--local-upstream` for origin-bound flows.
    - Verify: `document.compatMode` is `CSS1Compat`; the test lists no inline style/handler attributes.

22. **Orphan cleanup in R2 is not where the space is.**
    - Symptom: an orphan audit reclaims almost nothing though the bucket is large.
    - Cause: the bloat is referenced, un-optimized originals under a legacy prefix.
    - Fix: re-process per object in this order: download, resize, upload new key, verify (head), repoint the row, delete the old object; it is interrupt-safe and idempotent. Keep audits dry-run with a minimum object age.
    - Verify: bucket size before/after, and a sample of live URLs still return 200.

## Pre-flight checklist

- [ ] No secret read at module scope; boot guard throws on missing production bindings.
- [ ] Every dashboard variable exists in config or is type Secret.
- [ ] Built bundle run under `wrangler dev` (not just the framework dev server).
- [ ] Generated config's bindings match the live version's bindings.
- [ ] Deploy job green, health commit equals main tip, live schedules match config.
- [ ] Database client chosen by URL host, with a loud failure for unknown hosts.
- [ ] Deploy command ships an allowlist, not a directory; correct account confirmed.
- [ ] First run of any new deploy workflow watched to completion.
- [ ] Outbound dependencies probed from a Worker, not a laptop.
