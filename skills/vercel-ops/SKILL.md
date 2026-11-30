---
name: vercel-ops
description: Use when deploying to or debugging a Vercel project - "is my push live?", a user says they still see the old version, a pasted build error, env vars added via CLI, cron jobs, Next.js Server Actions that do nothing, uploads that silently fail, security headers missing, preview/production database isolation, or quota and image-optimization limits.
---

# Vercel operations

Vercel's failure modes are mostly silent: a push that never queued, a cron that returns 405, a Server Action rejected at the edge, a header block that is ignored. The platform status ("Ready") rarely answers the question you are really asking. Each trap below ends with a check that can fail.

## Traps

1. **"Ready" does not mean your commit is live.**
   - Symptom: you claim a fix is deployed because the latest deployment shows Ready; it is the previous commit.
   - Cause: status describes the latest queued deployment, not the latest pushed commit. Deployment age comparisons fail on timezones.
   - Fix: compare SHAs. Read the build log header with `vercel inspect <deployment-url> --logs` (it contains the commit) and compare to `git ls-remote origin main`.
   - Verify: the two SHAs match; in a monorepo with several projects, check each project whose paths the commit touched.

2. **The Hobby plan silently drops deployments past 100 per rolling 24 hours.**
   - Symptom: a push lands on the remote but no deployment appears; the project list looks unchanged.
   - Cause: the quota is per project, counts git and CLI builds, and git pushes surface no error. The CLI returns "Resource is limited ... try again in 24 hours".
   - Fix: batch fixes into fewer pushes, wait for the rolling window, or move admin/content writes to paths that do not need a deploy. Empty-commit retriggers burn a slot and prove nothing.
   - Verify: `vercel --prod` shows the quota error verbatim, or no new entry appears within a minute of a push that touched the app.

3. **A pasted error log can be stale.**
   - Symptom: someone pastes a red build failure and says the deploy failed again.
   - Cause: the dashboard keeps a failed deployment's log forever; later commits may have deployed cleanly.
   - Fix: before touching code, list deployments for the project (newest first) and compare. If the newest production deployment is Ready, say the log is stale and cite the failing commit and the newer green commits.
   - Verify: the SHA in the pasted log equals the newest deployment's SHA only when the failure is current.

4. **"I still see the old version" has three different causes.**
   - Symptom: user insists nothing changed after several commits.
   - Cause: (a) server stale or alias not moved (custom domains may not follow the latest deployment), (b) a stale tab holding old HTML (CSS URLs are fingerprinted, so old HTML plus new CSS can render oddly), (c) the source change was not where you thought.
   - Fix: run a ladder: deployment SHA vs local HEAD, alias list, curl live HTML for the new string, curl with a cache-busting query, curl the linked CSS bundle for the rule, inspect `cache-control` and `x-vercel-cache`.
   - Verify: each rung is a separate curl; stop at the first one that disagrees.

5. **Piping a value with `echo` into `vercel env add` stores a trailing newline.**
   - Symptom: sitemap URLs contain a line break in the middle; or a build fails with "contains leading or trailing whitespace, which is not allowed in HTTP header values" for a variable used as a header (cron secret and similar).
   - Cause: the CLI reads stdin verbatim; the dashboard does not trim either.
   - Fix: remove the variable and re-add with `printf '%s' "$VALUE" | vercel env add NAME production`, then redeploy. Same rule for any CLI that reads stdin literally. Generate clean secrets with `openssl rand -base64 32 | tr -d '\n/+='`.
   - Verify: read the value back and check its byte length; confirm the rendered output after a fresh deploy.

6. **`vercel env pull` returns empty strings for integration-provisioned secrets.**
   - Symptom: a storage token is present in production but empty locally, so local uploads fail.
   - Cause: integration-managed secrets are encrypted and intentionally not decrypted by the CLI.
   - Fix: do admin work against the deployed URL, copy the token once from the integration page into the local env file, or create a separate token through the integration's own CLI.
   - Verify: the deployed admin works; local env file holds a non-empty value.

7. **A database integration injects the same URL into Production and Preview.**
   - Symptom: preview deployments write to the production database; an isolation CI gate cannot tell the scopes apart.
   - Cause: the marketplace integration sets one value for all scopes.
   - Fix: create a separate database branch for preview, remove the integration-managed variables, and add explicit per-scope values (pooled and direct URLs) using `printf`.
   - Verify: list env for production and for preview; both names exist and the underlying URLs differ.

8. **The legacy `routes` array silently disables the `headers` block.**
   - Symptom: a complete CSP/frame/HSTS configuration exists in `vercel.json` but responses carry none of it.
   - Cause: when `routes` is present, `headers` is ignored.
   - Fix: use `rewrites`/`redirects` instead of `routes` (a catch-all 404 fallback can be expressed as a rewrite with a negative-lookahead source).
   - Verify: `curl -sI https://<prod-domain>/` shows the headers; trust the response, not the JSON.

9. **Cron jobs call routes with GET.**
   - Symptom: a scheduled job looks configured but never runs; no deploy error.
   - Cause: Vercel Cron sends GET by default; a Next.js route exporting only POST answers 405 on every fire.
   - Fix: factor the handler and export it as both `GET` and `POST` (keep the bearer-secret check).
   - Verify: curl the route with the method and secret the cron uses and expect 200; check function logs after the next fire.

10. **Module-level mutable state and bare fire-and-forget do not survive serverless.**
    - Symptom: "real-time updates sometimes do not arrive"; notifications sometimes never send.
    - Cause: module variables (counters, caches, SSE client sets, rate-limit buckets) are per instance and diverge when the platform scales out; a promise left running after the response can be killed.
    - Fix: keep shared state in a database row, a key-value store or a pub/sub service; wrap post-response work in `after()` from `next/server` so the instance stays alive until it completes.
    - Verify: test against two instances or a fresh cold start; confirm the background work's side effect appears.

11. **`--yes` in an unlinked directory creates a new project.**
    - Symptom: the CLI deploy succeeds, the real site stays stale; the URL contains the folder or branch name.
    - Cause: `--yes` means "create what is needed". A directory without `.vercel/project.json` (every fresh worktree or clone, since that folder is gitignored) gets a new project named after it. A local `build --yes` can create one too.
    - Fix: link explicitly first (`vercel link --yes --project <name>`), confirm the project name in `.vercel/project.json`, then deploy. Remove stray projects afterwards.
    - Verify: the deploy URL is the project's own domain, not directory-derived.

12. **Server Actions fail with a silent 403 on non-canonical hostnames.**
    - Symptom: a button does nothing on a team alias, custom domain or preview URL but works on the canonical URL; the database shows no write.
    - Cause: the framework's CSRF guard compares Origin to Host, and the edge may rewrite Host on aliases and custom domains.
    - Fix: list every reachable host in `experimental.serverActions.allowedOrigins` (canonical, team alias, preview wildcards, custom domains).
    - Verify: invoke the action from each hostname and confirm the POST returns 200 and a row is written.

13. **Platform body-size cap rejects large Server Action uploads before your function runs.**
    - Symptom: a file form "does nothing"; runtime logs show page GETs but no POST; raising the framework `bodySizeLimit` changes nothing.
    - Cause: two limits stack; the platform cap (about 4.5 MB on Hobby, higher on paid plans) is not configurable per route and rejects at the edge.
    - Fix: upload directly from the browser to blob storage with the client upload helper and send only the resulting URL to a small action.
    - Verify: upload a file above the cap and confirm a POST reaches the function and the row stores the URL.

14. **`updateTag` and `revalidateTag` invalidate different caches.**
    - Symptom: admin writes succeed but the site keeps serving the old data until the next deploy; it compiles cleanly.
    - Cause: `unstable_cache` entries are invalidated only by `revalidateTag`; `updateTag` only affects the `"use cache"` + `cacheTag()` API. In Next 16, one-argument `revalidateTag` is also a type error.
    - Fix: pair each cache API with its invalidator (`revalidateTag(tag, { expire: 0 })` for immediate admin writes), or migrate fully to `"use cache"`.
    - Verify: grep every `unstable_cache`, map its tag to the invalidation call, then edit data and re-read the page.

15. **Image optimization quota is account-wide on Hobby.**
    - Symptom: one project's heavy image use starves every other project on the account.
    - Cause: the transformation cap is shared and the dashboard shows no per-project breakdown.
    - Fix: set `images.unoptimized: true` for admin or internal apps; keep optimization for customer-facing sites with many images.
    - Verify: usage stops climbing from the opted-out project.

16. **Blob delete returns before the CDN stops serving the file.**
    - Symptom: a test that deletes then fetches the URL flakes with 200.
    - Cause: the record is removed immediately; edge copies linger for minutes.
    - Fix: trust the delete call's success; for replace flows write the new object, swap the database reference, then delete the old one. If propagation matters, poll with backoff.
    - Verify: the old URL returns 404 within a few minutes, never assert it immediately.

## Pre-flight checklist

- [ ] Deployment SHA equals remote main tip (per affected project).
- [ ] Directory is linked to the intended project before any `--yes` command.
- [ ] Env values added with `printf`, read back, no stray whitespace.
- [ ] Preview and production scopes use different database URLs.
- [ ] Response headers checked with `curl -sI` on production, no `routes` array.
- [ ] Cron routes export GET; Server Action hosts are in `allowedOrigins`.
- [ ] Uploads above the platform cap go direct to storage.
- [ ] Cache API and invalidator pairing verified after an admin write.
- [ ] Shared state is out of module scope; post-response work is in `after()`.
