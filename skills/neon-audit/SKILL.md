---
name: neon-audit
description: Use when auditing Neon Postgres projects for misconfiguration or unexpected cost: "why is my Neon bill high", "which database never sleeps", compute/CU-hour spikes, autosuspend or autoscaling questions, or before and after adding a cron, poller, healthcheck or cache TTL to a Neon-backed app.
---

# Neon misconfiguration audit

Neon bills **compute**, not queries. On the Launch plan that is $0.106 per CU-hour with no included hours, and $0.35 per GB-month of storage; Scale is $0.222 per CU-hour (neon.com/pricing, checked 2026-12-23). Storage and branches are usually noise, so the audit reduces to two numbers per project:

```
CU-h  =  active_hours  x  average_CU
         how often the     the autoscaling
         compute is awake  FLOOR, usually (min_cu)
```

Surprising bills are almost always one of those two factors, rarely the query load. A project doing almost nothing can outspend a live storefront.

## Run the auditor

```bash
python3 <skill dir>/scripts/neon-audit.py             # all projects
python3 <skill dir>/scripts/neon-audit.py --repo .    # also scan a repo for compute pinners
```

It needs `NEON_API_KEY` (or the neonctl credentials file) and is **read-only**: it never PATCHes an endpoint. Its price defaults to the Launch figure above; set `NEON_CU_HOUR_USD` (and `NEON_INCLUDED_CU_H` if your contract includes hours) for another plan. Confirm each finding in the repo before proposing a change.

## Factor 1: active hours (is it ever asleep?)

Neon suspends a compute after its autosuspend timeout (default 300 s). "Never sleeps" shows as `active_hours ~ elapsed_hours`. Anything that touches Postgres at an interval **shorter than the timeout** resets it, so the compute never scales to zero. Consolidating five pollers into one changes nothing; only lengthening the interval past the timeout does.

| # | Pinner | Where it hides |
|---|---|---|
| 1 | Cron or `setInterval` issuing a PG query | app code, job runners, platform crons |
| 2 | A `/health` endpoint that runs `SELECT 1` | polled every ~30 s by the host or an uptime monitor: a guaranteed pinner |
| 3 | A cache TTL shorter than the traffic gap | `revalidate`, framework data caches, Redis TTLs |
| 4 | An always-on staging pointed at a Neon branch | PaaS environments run 24/7 and do not auto-sleep |
| 5 | A synthetic check hitting a DB-backed route | uptime pingers, page-load monitors |

Do not assume a `setInterval` pins Postgres: most touch Redis or memory. Only a PG query per tick counts; read the handler.

## Factor 2: the CU floor

`autoscaling_limit_min_cu` is charged for every second the compute is awake, working or not. A project pinned awake at `min_cu = 1` costs 4x the same project at `0.25`. If `compute_time / active_time ~ min_cu`, the bill is the floor, not the workload. `autoscaling_limit_max_cu` is the blast radius of a runaway query.

## Rules

| # | Rule |
|---|---|
| N1 | `active_hours / elapsed_hours > 0.9` means something pins it. Find the pinner; do not call it normal traffic. |
| N2 | `min_cu > 0.25` needs a written justification. Pre-launch and low-traffic projects belong at `0.25`. |
| N3 | `max_cu` should reflect real peak. A brochure site does not need 8. |
| N4 | A poller interval must exceed the suspend timeout. Consolidation is not a fix. |
| N5 | A liveness endpoint must never touch the DB. Put dependency checks on a separate readiness path that is not polled every 30 s. |
| N6 | A cache TTL is a wake schedule. With complete event invalidation, no TTL; a TTL only masks an uninvalidated write path. |
| N7 | No always-on staging on a Neon branch, and clean the workflow YAMLs or CI re-creates it. |
| N8 | Keep branches few. CI should use a postgres service container, never a Neon branch per run. |
| N9 | A pooled `DATABASE_URL` needs `?pgbouncer=true`; `DIRECT_URL` uses the unpooled host. |
| N10 | A platform integration that injects one shared `DATABASE_URL` across scopes must be overridden per environment, or previews write to production. |
| N11 | Backups must assert row counts, not just an exit code: an exit-0 dump can archive an empty database. |
| N12 | `history_retention_seconds` is storage you pay for. Long retention on a low-value project is a choice, not a default to keep. |

## Facts that get misread: check before asserting

- **`suspend_timeout_seconds: 0` means "use the plan default (300 s)", not "never suspend".** `-1` is the value that never suspends. Report the effective value.
- **You cannot lower autosuspend below the plan minimum**: the API rejects it. Launch is fixed at 5 minutes (or off); Scale allows 1 minute to 1 week. So on Launch the levers are: remove the pinner, lower `min_cu`, delete idle projects.
- **A deleted project vanishes from the API but not from the invoice.** An audit run right after a deletion under-reports the coming bill. Note the date and add back what it consumed, or wait a full billing period before declaring the saving.
- The personal user may report `plan: free`; the real plan is on the organisation (`GET /organizations/{org_id}`). `neonctl` has no `endpoints` command; use `GET /projects/{id}/endpoints`.

## Order of attack

Rank by CU-h and fix in this order, which is usually the reverse of where the code smell looks worst:

1. Delete or downgrade idle projects.
2. Lower `min_cu` to `0.25` where there is no measured need.
3. Remove the pinners so the compute can suspend at all.
4. Only then look at query efficiency; it rarely moves the bill.

## Reporting

Per project: CU-h, active/elapsed ratio, min/max CU, the named pinner with `file:line`, and the projected monthly saving in currency. A finding without a named pinner is a guess. Never PATCH an endpoint during an audit: propose the change, state the saving, and let the owner approve, because changing `min_cu` on a live database restarts its compute.
