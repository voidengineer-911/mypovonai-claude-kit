---
name: neon-postgres-ops
description: Neon Postgres operational traps. Use when writing or reviewing a DATABASE_URL/DIRECT_URL for a Neon-backed project, writing test setup/teardown code (TRUNCATE, migrate reset), configuring a CI job's database, wrapping a Prisma Serializable transaction, diagnosing "auth broken for everyone" / P2024 / P2028 / P2034 / 42P05, setting up or auditing backups and recovery, or touching Neon branches, PITR or connection pooling. Load it BEFORE writing the code.
---

# Neon Postgres Ops

A pre-flight checklist for anything that touches a Neon connection string, a test database reset, a high-isolation transaction, or backup and restore.

## 1. A pooled `DATABASE_URL` needs `?pgbouncer=true`

Neon's pooled endpoint (host contains `-pooler`) is PgBouncer in transaction mode. Prisma's prepared statements break under it: the statement lives on one backend connection and the next query may land on another. Symptoms appear only under concurrent load, never in solo dev:

```
prepared statement "s_42" already exists (code 42P05)
Transaction already closed: Expired (code P2028)
```

Fix: append `&pgbouncer=true` (or `?pgbouncer=true`). The `.env` is gitignored, so the deployed host's environment needs the same fix and a redeploy.

## 2. `DIRECT_URL` points at the UNPOOLED host

If `schema.prisma` declares `directUrl`, it drives `migrate deploy`, `migrate dev` and `db pull`: DDL and session-mode work that transaction-mode pooling corrupts. Drop `-pooler` from the host. It does not need `pgbouncer=true`; keep `sslmode=require`.

Exception: the `@neondatabase/serverless` HTTP/WebSocket driver and `@prisma/adapter-neon` do not use persistent pooled TCP with prepared statements, so the trap does not apply. Check which path the project uses.

Scan: `grep -rl "DATABASE_URL.*-pooler" --include=".env*" .`

## 3. Destructive test resets need a guard

A `TRUNCATE` or `migrate reset` helper run locally with a `.env` that points at production wipes production. Every "invalid credentials for everyone" report should first be checked as "is the database empty?".

Any destructive reset MUST refuse to run unless the target is provably local or CI (host is `localhost`, `127.0.0.1` or the CI service name, and/or the database name contains `test`) AND is not a managed cloud host (`neon.tech`, `supabase`, `railway`, `amazonaws`, `rds`, `azure`, `gcp`, `render`); otherwise throw. Prefer a dedicated `TEST_DATABASE_URL` the harness requires outright, never a fallback to `DATABASE_URL`.

## 4. CI integration tests: an ephemeral Postgres container, never a shared branch

Stateful tests against a shared Neon branch pollute each other: they pass per file and fail on the full run, and the failing set shifts with ordering. That is a design problem. Durable fix:

1. A per-run `postgres:<major>` service container matching Neon's major version: clean every run, much faster than network round trips, no secrets (fork PRs get coverage).
2. If the app uses RLS, mirror Neon's role model on the container (owner role `BYPASSRLS`, app role `NOBYPASSRLS`) and create it before migrations.
3. Per-file `TRUNCATE ... RESTART IDENTITY CASCADE` in `beforeAll`, hard-guarded to run only when an explicit CI flag is set AND the host is local.

## 5. Parallel test files + shared DB + TRUNCATE in `beforeAll` = a silent race

If the runner parallelises files and each one truncates the same database, one file can wipe another's freshly seeded rows. Every file passes alone; only the full run fails. Serialise files (vitest `fileParallelism: false`, jest `--runInBand`), or use a schema per worker or a per-test rolled-back transaction. A green single-file run is never proof: run the exact CI command.

## 6. Serializable transactions need a bounded retry on P2034

`$transaction(cb, { isolationLevel: Serializable })` prevents races, but Postgres aborts conflicting writers with **P2034** under concurrency, which reaches users as HTTP 500. Wrap every Serializable transaction in a bounded retry (about 4 attempts, exponential backoff with jitter) that retries ONLY P2034; business errors and other codes must propagate at once. Duck-type on `err.code === 'P2034'` rather than `instanceof Prisma.PrismaClientKnownRequestError`: tests that mock the client make the class `undefined` and `instanceof undefined` throws.

## 7. Never share one small pool between auth and a high-volume webhook path

A webhook or background handler holding interactive transactions on the same client as login will starve login under a burst: the pool fills, login waits `pool_timeout` and throws **P2024**. It looks like "auth is broken for everyone" while `/health` (no DB) stays 200, and the provider's retries amplify the storm. Signature: `/health` fast, login slow then 500 at about `pool_timeout`. Test login with a proper `Origin` header or an origin gate's fast 403 hides the real hang; check `pg_stat_activity` for `idle in transaction` rows and their age.

Fixes in order: raise `connection_limit` (and set `pool_timeout`) in the service environment; make webhook routes ACK 200 and enqueue, with the heavy work in a worker on its own pool; give auth its own small client. `connection_limit` is the client pool, not Postgres `max_connections`.

## 8. Backups: dumps (DR) plus PITR (primary recovery), both TESTED

- Daily `pg_dump` of the DIRECT (unpooled) connection string, pulled live from `neonctl`, never from a `.env` that may be a placeholder. `pg_dump` must be at least the server's major version or dumps come out empty. Assert row counts after the dump.
- **PITR is the primary recovery path**: branch at any timestamp inside the retention window. Default retention is short; raise it to the plan maximum via the API (`history_retention_seconds`; there is no neonctl flag). Restore with `neonctl branches create --parent <main> --timestamp <ISO-UTC>`.
- **An untested restore is a hope.** Drill both paths on throwaway branches regularly: PITR at N minutes ago plus a counts check, and dump restore into an empty schema plus a counts check. Plain SQL dumps without `--clean` need `DROP SCHEMA public CASCADE` first; dump restores do not preserve RLS runtime wiring, so re-apply it.
- Per-commit snapshot branches cost real money at scale; do not use them as backups.
- Silent always-on cost: an endpoint with `min_cu == max_cu` cannot scale down, and one that is queried more often than its suspend timeout never suspends. In the API, `suspend_timeout_seconds` `0` means the plan default (300 s) and `-1` means never suspend. Check `GET /api/v2/projects/<id>/endpoints`; lower `min_cu`, then find the cron, poller or health check that keeps it awake (see `neon-audit`).
- Headless jobs (cron, launchd, CI) must authenticate with `NEON_API_KEY`, never interactive OAuth: the token expires between runs and `neonctl` falls back to opening a browser, hanging the job.

## Pre-flight checklist

- [ ] Pooled `DATABASE_URL` has `?pgbouncer=true` (unless on the serverless HTTP path)
- [ ] `DIRECT_URL` (if declared) points at the unpooled host
- [ ] Every TRUNCATE/reset helper refuses non-local, non-CI and managed-cloud hosts
- [ ] CI integration tests use an ephemeral postgres container
- [ ] Parallel test files are serialised if they share a database
- [ ] Every Serializable transaction has a bounded P2034 retry
- [ ] No webhook/background handler shares a small pool with auth
- [ ] PITR retention raised; both restore paths drilled, not assumed
