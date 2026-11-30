---
disable-model-invocation: true
name: railway-ops
description: Railway deployment and operations traps. Use when deploying to Railway, debugging a build or crash loop, setting or deleting Railway env vars, writing or reviewing railway.json or a Dockerfile build config, redeploying from source or rolling back a service, diagnosing a stuck/WAITING deploy or a monorepo service deploying on unrelated changes, or reading Railway logs. Load it BEFORE running a `railway` command you have not run before.
---

# Railway Ops

A pre-flight check before running `railway` commands or touching `railway.json`. Each trap is one that silently did the wrong thing in production.

## CLI v4 has no `--unset`: delete a variable through the GraphQL API

As of CLI 4.12, `railway variables --service api --unset FOO` no longer exists and `--set "FOO="` is rejected (`Invalid variable format`). Old docs and scripts that use `--unset` are stale. Delete through the API:

```bash
curl -s -X POST 'https://backboard.railway.com/graphql/v2' \
  -H "Authorization: Bearer $RAILWAY_API_TOKEN" -H 'Content-Type: application/json' \
  -d "{\"query\":\"mutation { variableDelete(input: { projectId: \\\"$PROJECT\\\", environmentId: \\\"$ENV\\\", serviceId: \\\"$SERVICE\\\", name: \\\"FOO\\\" }) }\"}"
# expects {"data":{"variableDelete":true}}
```

Use an API token created in the Railway dashboard (the CLI's own login token lives in the OS keychain, not in `~/.railway/config.json`, which only holds project/environment/service link ids). The change is queued: `railway redeploy --service <name> --yes` rolls a new instance. Verify with `railway variables --service <name> --kv` AND confirm the running behaviour changed: for variables used as code skip-predicates, the config view is not runtime truth. A GraphQL `200` with an `errors` array is not success; read the body.

## `railway.json` lives in the SERVICE's root directory

Railway reads `railway.json` / `railway.toml` from the service's configured `rootDirectory`, not necessarily the repo root. Confirm the live service's builder (Dockerfile, Nixpacks, Railpack) in the dashboard before trusting a doc that says which one it uses; build behaviour drifts. Let the platform inject `PORT`; do not hard-code a port in the start command. In a monorepo the build may run across ALL workspaces, so a broken unrelated workspace can fail this service's deploy. Pin `prisma generate` in the database package's own build script.

## Monorepo: gate deploys with `watchPatterns`

A service with a `rootDirectory` still triggers on EVERY push to the branch by default, including commits entirely outside its root. A frontend-only commit kicks (then auto-cancels) a backend deploy and shows a confusing "deployment failed" row that is really a skipped no-op. Fix in the service's own `railway.json`:

```json
{ "build": { "builder": "NIXPACKS", "watchPatterns": ["backend/**"] } }
```

Patterns are repo-root-relative globs, version-controlled (preferable to the dashboard toggle).

## Redeploy from source with `--from-source`, never `railway up`

`railway up` uploads your LOCAL working directory as the build context. For a monorepo with a `rootDirectory` this builds the wrong structure (`Cannot find module` crashes) and, because it replaces the live deploy immediately, can take production down. Use `railway redeploy --service <svc> --environment <env> --from-source --yes`: it builds the configured GitHub source with the service's real build config (same as an auto-deploy) and bypasses a stuck "Wait for CI" gate. It is also how you roll back to a known-good commit.

## A deploy stuck on WAITING / a CI gate that never clears

1. **Self-hosted runners offline.** If a repo variable routes CI to self-hosted runners and they are offline, every gated workflow queues forever and deploys freeze without an obvious error (code can go stale for days). Flip the variable to hosted runners until they are reliably back, then flip it back.
2. **A stale queued run holds a `concurrency` group.** With `cancel-in-progress: false`, a run that queued during an outage can sit `pending` and block every newer run, including the one that should deploy your merge. `gh run cancel <id>`, and when re-enabling CI cancel the runs that queued DURING the outage too.

## Warn-and-continue migrations are a trap

A `start.sh` that runs `prisma migrate deploy` and, on failure, logs a warning and starts the app anyway means a migration can silently fail to apply with no crash. Verify it landed:

```bash
psql "$DIRECT_URL" -tAc "select migration_name from _prisma_migrations where migration_name like '%<name>%' and finished_at is not null"
```

"Deploy succeeded" is not proof the migration ran. Prefer an alert over silent continuation.

## Reachability checks: do not false-fail on non-5xx

A bot-protected host can return 403 to a CI runner's IP and 200 to a browser. `curl -f` reads that as "down". Treat any status below 500 as reachable in a post-deploy check; fail only on `000` or 5xx.

## Other gotchas

- **Prisma CLI drift.** A bare `npx prisma` fetches the latest major, which can reject `url`/`directUrl` fields your older schema still uses. Run the pinned `./node_modules/.bin/prisma` for production migrations.
- **Interactive prompts.** `railway logs` / `railway variables` without `--service`/`--environment` prompt when the linked environment has no default service. Always pass both in scripts and non-TTY contexts.
- **A crash loop that shows only the npm banner** usually dies at require time, before any log line flushes. Pull `railway logs --json` for restart timestamps, then look for a synchronous `process.exit(1)` on a missing env var near the top of the entrypoint.

## Pre-flight checklist

- [ ] Deleting an env var: GraphQL `variableDelete`, not `--unset`
- [ ] Confirmed the service's real builder and root directory in the dashboard
- [ ] Monorepo service has `watchPatterns` scoped to its own root
- [ ] Redeploying: `railway redeploy --from-source`, never `railway up`
- [ ] Stuck WAITING deploy: check runner health AND a wedged `concurrency` lock
- [ ] After a migration-bearing deploy: `_prisma_migrations` actually advanced
- [ ] Post-deploy reachability checks treat anything under 500 as healthy
