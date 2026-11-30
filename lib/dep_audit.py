#!/usr/bin/env python3
"""dep_audit.py - pure helpers behind bin/kit-fleet-dep-audit. No installs, no writes.

  dep_audit.py summarise <slug> <level>     stdin: one audit's output (npm / pnpm / yarn / bun, JSON or ndjson)
        prints nothing when clean, `!ERR<TAB><why>` when the audit did not run, else
        `<slug><TAB><counts><TAB><hit | hit | ...>` (first 6 hits). Each hit is `name (severity) advisory-url`.
  dep_audit.py fixpaths <level>             stdin: npm audit JSON; prints one JSON object per hit:
        {pkg, severity, advisory, kind: override|direct-bump|needs-human, patch, reason}

DESIGN RULE: unknown is never rendered as zero. A severity the parser cannot place counts as a HIT, labelled `unknown`:
a count of zero criticals is a finding; a count of unknowns is a blind spot, and the two must never look alike.

Fix paths use osv.dev (GET /v1/vulns/<id>) to find the first patched version of the package. The base URL is
$KIT_OSV_BASE (default https://api.osv.dev); $KIT_OSV_FIXTURE_DIR/<ID>.json is read instead of the network when set
(tests, offline use). A lookup that fails degrades to `needs-human`, never to a crash and never to a guess.
"""
import json
import os
import re
import sys
import urllib.error
import urllib.request

ORDER = {"info": 0, "low": 1, "moderate": 2, "medium": 2, "high": 3, "critical": 4}


def sev_of(raw):
    s = (raw or "").strip().lower()
    return s if s in ORDER else "unknown"


def _hits_npm(d, minr):
    hits = []
    for name, v in (d.get("vulnerabilities") or {}).items():
        sev = sev_of(v.get("severity"))
        if sev != "unknown" and ORDER[sev] < minr:
            continue
        url = ""
        for x in v.get("via") or []:
            if isinstance(x, dict):
                url = x.get("url", "") or str(x.get("source", ""))
                break
        hits.append((name, sev, url))
    return hits


def _hits_pnpm(d, minr):
    hits = []
    adv = d.get("advisories") or {}
    for v in adv.values() if isinstance(adv, dict) else adv:
        sev = sev_of(v.get("severity"))
        if sev != "unknown" and ORDER[sev] < minr:
            continue
        hits.append((v.get("module_name", ""), sev, v.get("url", "")))
    return hits


def _hits_bun(d, minr):
    # bun audit --json: { "<pkg>": [ { id, url, title, severity, vulnerable_versions } ] }
    hits = []
    for name, advs in d.items():
        if not isinstance(advs, list):
            continue
        for a in advs:
            if not isinstance(a, dict):
                continue
            sev = sev_of(a.get("severity"))
            if sev != "unknown" and ORDER[sev] < minr:
                continue
            hits.append((name, sev, a.get("url", "")))
    return hits


def _hits_ndjson(text, minr):
    """yarn classic (`auditAdvisory` lines) and yarn berry (`{value, children}` lines)"""
    hits, parsed = [], 0
    for line in text.splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            o = json.loads(line)
        except ValueError:
            continue
        parsed += 1
        if not isinstance(o, dict):
            continue
        if o.get("type") == "auditAdvisory":
            a = (o.get("data") or {}).get("advisory") or {}
            name, sev, url = a.get("module_name", ""), sev_of(a.get("severity")), a.get("url", "")
        elif "value" in o and isinstance(o.get("children"), dict):
            c = o["children"]
            name, sev, url = o.get("value", ""), sev_of(c.get("Severity")), c.get("URL", "")
        else:
            continue
        if sev != "unknown" and ORDER[sev] < minr:
            continue
        hits.append((name, sev, url))
    return hits, parsed


def summarise(slug, level):
    minr = ORDER.get(level, 3)
    text = sys.stdin.read()
    if not text.strip():
        print("!ERR\tno audit output")
        return
    try:
        d = json.loads(text)
    except ValueError:
        hits, parsed = _hits_ndjson(text, minr)
        if not parsed:
            print("!ERR\tunparseable audit output")
            return
        d = None
    if d is not None:
        if not isinstance(d, dict):
            print("!ERR\tunexpected output")
            return
        e = d.get("error")
        if e:
            print("!ERR\t%s" % ((e.get("summary") or e.get("code") or "audit error") if isinstance(e, dict) else e))
            return
        if "vulnerabilities" in d:
            hits = _hits_npm(d, minr)
        elif "advisories" in d:
            hits = _hits_pnpm(d, minr)
        else:
            hits = _hits_bun(d, minr) if d and all(isinstance(v, list) for v in d.values()) else []
    if not hits:
        return
    counts = {}
    for _, sev, _ in hits:
        counts[sev] = counts.get(sev, 0) + 1
    order = ["critical", "high", "moderate", "medium", "low", "info", "unknown"]
    cs = " ".join("%s:%d" % (k, counts[k]) for k in order if k in counts)
    print("%s\t%s\t%s" % (slug, cs, " | ".join("%s (%s) %s" % h for h in hits[:6])))


def osv_vuln(vid):
    fx = os.environ.get("KIT_OSV_FIXTURE_DIR")
    if fx:
        with open(os.path.join(fx, vid + ".json"), encoding="utf-8") as fh:
            return json.load(fh)
    base = os.environ.get("KIT_OSV_BASE", "https://api.osv.dev").rstrip("/")
    with urllib.request.urlopen(base + "/v1/vulns/" + vid, timeout=20) as r:  # noqa: S310 (fixed https base)
        return json.loads(r.read().decode("utf-8"))


def first_fixed(vuln, pkg):
    fixed = []
    for a in vuln.get("affected") or []:
        if (a.get("package") or {}).get("name") != pkg:
            continue
        for r in a.get("ranges") or []:
            for ev in r.get("events") or []:
                if ev.get("fixed"):
                    fixed.append(ev["fixed"])
    def key(v):
        return [int(x) if x.isdigit() else 0 for x in re.split(r"[.\-+]", v)]
    return sorted(set(fixed), key=key)[0] if fixed else None


def fixpaths(level):
    minr = ORDER.get(level, 3)
    d = json.load(sys.stdin)
    for name, v in (d.get("vulnerabilities") or {}).items():
        sev = sev_of(v.get("severity"))
        if sev != "unknown" and ORDER[sev] < minr:
            continue
        url = next((x.get("url", "") for x in v.get("via") or [] if isinstance(x, dict) and x.get("url")), "")
        m = re.search(r"(GHSA-[0-9a-z]{4}-[0-9a-z]{4}-[0-9a-z]{4})", url)
        out = {"pkg": name, "severity": sev, "advisory": m.group(1) if m else url, "kind": "needs-human", "patch": None, "reason": ""}
        direct = bool(v.get("isDirect"))
        fa = v.get("fixAvailable")
        if isinstance(fa, dict) and fa.get("isSemVerMajor"):
            out["reason"] = "the fix is a semver-major change of %s: needs a human decision" % fa.get("name", name)
        elif not m:
            out["reason"] = "no GHSA id in the advisory url, so no patched version can be looked up"
        else:
            try:
                fixed = first_fixed(osv_vuln(m.group(1)), name)
            except (OSError, ValueError, urllib.error.URLError) as e:
                out["reason"] = "osv lookup failed (%s)" % str(e).splitlines()[0][:80]
                fixed = None
            if fixed:
                if direct:
                    out.update(kind="direct-bump", patch={"dependencies": {name: ">=" + fixed}},
                               reason="bump the version spec in package.json to >=%s" % fixed)
                else:
                    out.update(kind="override", patch={"overrides": {name: ">=" + fixed}},
                               reason="add a leaf override to >=%s, then refresh the lockfile" % fixed)
            elif not out["reason"]:
                out["reason"] = "osv lists no patched version for %s yet" % name
        print(json.dumps(out, sort_keys=True))


if __name__ == "__main__":
    a = sys.argv[1:]
    try:
        if a[0] == "summarise":
            summarise(a[1], a[2])
        elif a[0] == "fixpaths":
            fixpaths(a[1])
        else:
            raise IndexError
    except IndexError:
        sys.stderr.write(__doc__)
        sys.exit(2)
