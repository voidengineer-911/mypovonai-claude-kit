#!/usr/bin/env python3
"""Read-only Neon cost/misconfiguration auditor.

Bills follow  CU-h = active_hours x average_CU.  In practice a surprising bill is
almost always one of those two factors, rarely the query load.  This script measures
both per project, then optionally greps a repo for the things that keep a
compute awake.

It never PATCHes anything.

Auth:  $NEON_API_KEY, else ~/.config/neonctl/credentials.json -> access_token
"""

import argparse
import datetime as dt
import json
import os
import pathlib
import re
import subprocess
import sys
import urllib.error
import urllib.request

API = "https://console.neon.tech/api/v2"
# Launch plan, neon.com/pricing, checked 2026-12-23: $0.106 per CU-hour, no included hours. Override for another plan.
CU_HOUR_USD = float(os.environ.get("NEON_CU_HOUR_USD", "0.106"))
INCLUDED_CU_H = float(os.environ.get("NEON_INCLUDED_CU_H", "0"))
DEFAULT_SUSPEND_S = 300  # what suspend_timeout_seconds=0 actually means

C = {
    "crit": "\033[91m", "warn": "\033[93m", "ok": "\033[92m",
    "dim": "\033[2m", "b": "\033[1m", "r": "\033[0m",
}


def color(s, k):
    return f"{C[k]}{s}{C['r']}" if sys.stdout.isatty() else s


def token():
    if os.environ.get("NEON_API_KEY"):
        return os.environ["NEON_API_KEY"]
    cred = pathlib.Path.home() / ".config/neonctl/credentials.json"
    if cred.exists():
        tok = json.loads(cred.read_text()).get("access_token")
        if tok:
            return tok
    sys.exit("no NEON_API_KEY and no ~/.config/neonctl/credentials.json")


def get(path, tok):
    req = urllib.request.Request(f"{API}{path}", headers={"Authorization": f"Bearer {tok}"})
    try:
        return json.load(urllib.request.urlopen(req, timeout=30))
    except urllib.error.HTTPError as e:
        return {"_error": f"HTTP {e.code}", "_body": e.read().decode()[:200]}


# ---------------------------------------------------------------- collect


def collect(tok):
    projects = get("/projects", tok).get("projects", [])
    out = []
    for p in projects:
        pid = p["id"]
        full = get(f"/projects/{pid}", tok).get("project", {})
        eps = get(f"/projects/{pid}/endpoints", tok).get("endpoints", [])
        branches = get(f"/projects/{pid}/branches", tok).get("branches", [])
        cu_h = full.get("compute_time_seconds", 0) / 3600
        active_h = full.get("active_time_seconds", 0) / 3600
        start = full.get("consumption_period_start")
        elapsed_h = 0.0
        if start:
            t0 = dt.datetime.fromisoformat(start.replace("Z", "+00:00"))
            elapsed_h = (dt.datetime.now(dt.timezone.utc) - t0).total_seconds() / 3600
        out.append({
            "name": full.get("name", p.get("name")),
            "id": pid,
            "cu_h": cu_h,
            "active_h": active_h,
            "elapsed_h": elapsed_h,
            # Neon reports compute_time across ALL endpoints; avg CU only means
            # something when the project has a single endpoint (all of ours do).
            "avg_cu": (cu_h / active_h) if active_h else 0.0,
            "min_cu": eps[0].get("autoscaling_limit_min_cu") if eps else None,
            "max_cu": eps[0].get("autoscaling_limit_max_cu") if eps else None,
            # 0 means "use the default", NOT "never suspend"; -1 is the value that never suspends.
            "suspend_s": (eps[0].get("suspend_timeout_seconds") or DEFAULT_SUSPEND_S) if eps else None,
            "suspend_raw": eps[0].get("suspend_timeout_seconds") if eps else None,
            "storage_gb": full.get("synthetic_storage_size", 0) / 1e9,
            "history_h": full.get("history_retention_seconds", 0) // 3600,
            "branches": [b["name"] for b in branches],
            "pg": full.get("pg_version"),
        })
    return sorted(out, key=lambda r: -r["cu_h"])


# ---------------------------------------------------------------- rules


def findings(p):
    """Return [(severity, rule, message, monthly_saving_usd)]."""
    f = []
    factor = (30.5 * 24 / p["elapsed_h"]) if p["elapsed_h"] > 1 else 0
    proj_cu_h = p["cu_h"] * factor
    ratio = (p["active_h"] / p["elapsed_h"]) if p["elapsed_h"] else 0

    if ratio > 0.9:
        # If it never sleeps, the whole floor is billed 24/7.
        f.append(("crit", "N1",
                  f"NEVER SLEEPS - awake {ratio*100:.0f}% of the period "
                  f"({p['active_h']:.0f}/{p['elapsed_h']:.0f} h). "
                  + ("Scale to zero is switched off." if p["suspend_raw"] == -1 else
                     f"Something resets the {p['suspend_s']}s suspend timer. Find the pinner."), 0))
    elif ratio > 0.5:
        f.append(("warn", "N1", f"awake {ratio*100:.0f}% of the period - check for a pinner", 0))

    if p["min_cu"] and p["min_cu"] > 0.25:
        # Dropping the floor saves proportionally on every awake hour.
        saving = proj_cu_h * (1 - 0.25 / p["min_cu"]) * CU_HOUR_USD
        f.append(("crit", "N2",
                  f"min_cu = {p['min_cu']} (floor billed every awake second). "
                  f"0.25 is the norm; this needs a written justification.", saving))

    if p["max_cu"] and p["max_cu"] >= 4:
        f.append(("warn", "N3",
                  f"max_cu = {p['max_cu']} - blast radius: a runaway query can bill "
                  f"{p['max_cu']} CU-h per hour (${p['max_cu']*CU_HOUR_USD:.2f}/h)", 0))

    if p["avg_cu"] and p["min_cu"] and abs(p["avg_cu"] - p["min_cu"]) < 0.03 and ratio > 0.5:
        f.append(("warn", "N2",
                  f"avg CU ({p['avg_cu']:.2f}) == the floor - you are paying for idle, "
                  f"not for work", 0))

    extra = [b for b in p["branches"] if b not in ("main", "production", "preview")
             and not b.startswith("prod-")]
    if extra:
        f.append(("warn", "N8", f"unexpected branches: {', '.join(extra)}", 0))

    if p["history_h"] > 24 and proj_cu_h < 20:
        f.append(("dim", "N12",
                  f"history retention {p['history_h']}h on a low-traffic project - "
                  f"storage you pay for; confirm it is deliberate", 0))

    if p["suspend_raw"] == -1:
        f.append(("warn", "", "suspend_timeout_seconds=-1: scale to zero is OFF, this compute never suspends", 0))
    if p["suspend_raw"] == 0:
        f.append(("dim", "", "suspend_timeout_seconds=0 means DEFAULT 300s, not 'never'", 0))

    return f, proj_cu_h


# ------------------------------------------------------- repo pinner scan

PINNERS = [
    # (label, regex, why)
    # Only */1..*/5 - a */15 or */30 cron leaves a gap longer than the 300s
    # suspend timeout and is exactly what we WANT, so matching it is pure noise.
    ("cron at or below the 5-minute suspend floor",
     r"cron:\s*['\"]\*/[1-5]\s+\*",
     "an interval <= 5 min resets the 300s suspend timer forever"),
    ("setInterval at or below the suspend floor",
     r"setInterval\([^,]*,\s*[1-5]\s*\*\s*60\s*\*\s*1000",
     "check the handler ACTUALLY issues a PG query - most touch Redis/memory"),
    # revalidate: 0..299. 300+ leaves a real sleep gap.
    ("short cache TTL (a wake schedule)",
     r"revalidate:\s*([0-9]|[1-9][0-9]|[12][0-9][0-9])\s*[,}\n]",
     "a TTL under ~300s re-queries Postgres on the first visitor of each window"),
    # Only handlers, not comments or doc lines - and only ASYNC ones, since a
    # synchronous handler cannot be awaiting a query.
    ("async /health handler (may touch the DB)",
     r"(healthcheckPath|\.(get|all)\(\s*['\"][^'\"]*/health[^'\"]*['\"]\s*,\s*async)",
     "a liveness probe is polled every ~30s - it must never touch the DB. "
     "Confirm which path the platform's healthcheckPath actually names."),
]


def scan_repo(root):
    print(color(f"\n{'='*78}\nrepo pinner scan: {root}\n{'='*78}", "b"))
    hits = 0
    for label, pattern, why in PINNERS:
        try:
            out = subprocess.run(
                ["grep", "-rnE", pattern, str(root),
                 "--include=*.ts", "--include=*.tsx", "--include=*.js",
                 "--include=*.mjs", "--include=*.json", "--include=*.yml",
                 "--exclude-dir=node_modules", "--exclude-dir=.next",
                 "--exclude-dir=.git", "--exclude-dir=dist"],
                capture_output=True, text=True, timeout=60).stdout.strip()
        except Exception:
            continue
        lines = [l for l in out.splitlines() if l][:12]
        if not lines:
            continue
        hits += len(lines)
        print(f"\n{color(label, 'warn')}\n  {color(why, 'dim')}")
        for l in lines:
            print(f"    {l[:150]}")
    if not hits:
        print(color("  no obvious pinners found", "ok"))
    print(color("\n  NOTE: a match is a CANDIDATE, not a finding. Open each one and "
                "confirm it issues a Postgres query per tick.", "dim"))


# ---------------------------------------------------------------- report


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--repo", help="also scan this repo for compute pinners")
    ap.add_argument("--json", action="store_true")
    a = ap.parse_args()

    tok = token()
    rows = collect(tok)
    if a.json:
        print(json.dumps(rows, indent=2))
        return

    print(color(f"\n{'='*78}\nNeon consumption - current billing period\n{'='*78}", "b"))
    print(f"{'project':22} {'CU-h':>7} {'awake':>7} {'avgCU':>6} {'min':>5} {'max':>5} "
          f"{'GB':>5} {'proj/mo':>8} {'$/mo':>7}")
    print("-" * 78)

    total_now = total_proj = total_saving = 0.0
    allf = []
    for p in rows:
        f, proj = findings(p)
        allf.append((p, f))
        total_now += p["cu_h"]
        total_proj += proj
        total_saving += sum(x[3] for x in f)
        ratio = (p["active_h"] / p["elapsed_h"] * 100) if p["elapsed_h"] else 0
        sev = "crit" if any(x[0] == "crit" for x in f) else ("warn" if any(x[0] == "warn" for x in f) else "ok")
        print(f"{color(p['name'][:21].ljust(22), sev)} {p['cu_h']:7.1f} {ratio:6.0f}% "
              f"{p['avg_cu']:6.2f} {str(p['min_cu']):>5} {str(p['max_cu']):>5} "
              f"{p['storage_gb']:5.2f} {proj:8.0f} {proj*CU_HOUR_USD:7.2f}")

    print("-" * 78)
    over = max(0, total_proj - INCLUDED_CU_H)
    print(f"{'TOTAL':22} {total_now:7.1f} {'':7} {'':6} {'':5} {'':5} {'':5} "
          f"{total_proj:8.0f} {total_proj*CU_HOUR_USD:7.2f}")
    print(f"\n  projected month: {total_proj:.0f} CU-h | {INCLUDED_CU_H:.0f} included "
          f"| billed {over:.0f} = {color(f'${over*CU_HOUR_USD:.2f}', 'crit' if over else 'ok')} "
          f"of compute at ${CU_HOUR_USD}/CU-h (storage is extra)")

    print(color(f"\n{'='*78}\nfindings (ranked by saving)\n{'='*78}", "b"))
    any_f = False
    for p, f in sorted(allf, key=lambda t: -sum(x[3] for x in t[1])):
        real = [x for x in f if x[0] != "dim"]
        if not real:
            continue
        any_f = True
        print(f"\n{color(p['name'], 'b')}  {color(p['id'], 'dim')}")
        for sev, rule, msg, saving in f:
            tag = f"[{rule}]" if rule else "[note]"
            money = color(f"  -> saves ~${saving:.0f}/mo", "ok") if saving > 1 else ""
            print(f"  {color(tag, sev if sev in C else 'dim')} {msg}{money}")
    if not any_f:
        print(color("  clean", "ok"))

    if total_saving > 1:
        print(f"\n  {color(f'identified savings: ~${total_saving:.0f}/mo', 'ok')} "
              f"(config only - pinner fixes are additional)")

    print(color("\n  Fix order: delete/downgrade idle projects -> lower min_cu -> remove "
                "pinners -> only then query tuning.", "dim"))
    print(color("  On Launch autosuspend is fixed at 300s (or off), so lowering it is not an "
                "option there.", "dim"))

    if a.repo:
        scan_repo(pathlib.Path(a.repo).resolve())


if __name__ == "__main__":
    main()
