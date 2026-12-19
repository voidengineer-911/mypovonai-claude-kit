#!/usr/bin/env python3
"""drain_eligible.py - ONE definition of "a PR the drain can merge", shared by bin/kit-drain (and any watcher).

classify(pr) -> "ok" or a reason: draft | hold | conflict | nochecks | pending | red
    A PR is `ok` when it is not a draft, not labelled `hold`, mergeable == MERGEABLE, has at least one check (zero
    checks = CI has not started, never green), every check is COMPLETED, and none failed. A pending PR is not "ok": it
    is still working, which is not a stall.

CLI:
  drain_eligible.py states [--only N,N] [--hold-risky] [--risky-label L] [--passed-label L]
        stdin: gh pr list --json number,mergeable,statusCheckRollup,isDraft,labels,headRefOid
        prints "<pr> <sha> <state>" for EVERY PR (after --only); state is one of classify()'s reasons, `held` (a risky-path
        PR without its review label while --hold-risky), or `ready`.
  drain_eligible.py main --max-ahead N --ahead A
        stdin: gh run list --json databaseId,status,conclusion,headSha (newest first)
        prints "<verdict> <sha9> <run-id>": green | full (green, but A >= N merges sit on top: wait for main CI) |
        red | pending | unknown
"""
import json
import sys

BAD = ("FAILURE", "CANCELLED", "TIMED_OUT", "STARTUP_FAILURE", "ACTION_REQUIRED", "ERROR")


def _labels(pr):
    return {l.get("name") for l in pr.get("labels") or []}


def _status(c):
    if c.get("__typename") == "StatusContext":
        return "IN_PROGRESS" if c.get("state") in ("PENDING", "EXPECTED") else "COMPLETED"
    return c.get("status")


def _conclusion(c):
    if c.get("__typename") == "StatusContext":
        return c.get("state")
    return c.get("conclusion") or ""


def classify(pr):
    if pr.get("isDraft"):
        return "draft"
    if "hold" in _labels(pr):
        return "hold"
    if pr.get("mergeable") == "CONFLICTING":
        return "conflict"
    checks = pr.get("statusCheckRollup") or []
    if any(_status(c) == "COMPLETED" and _conclusion(c) in BAD for c in checks):
        return "red"
    if not checks:
        return "nochecks"
    if any(_status(c) != "COMPLETED" for c in checks) or pr.get("mergeable") != "MERGEABLE":
        return "pending"
    return "ok"


def states(argv):
    only = None
    hold = "--hold-risky" in argv
    arg = lambda k, d: argv[argv.index(k) + 1] if k in argv else d  # noqa: E731
    if "--only" in argv:
        only = {x for x in arg("--only", "").split(",") if x}
    risky, passed = arg("--risky-label", "risky-path"), arg("--passed-label", "ai-review-passed")
    prs = json.load(sys.stdin)
    for pr in sorted(prs, key=lambda p: p.get("number", 0)):
        n = str(pr.get("number"))
        if only is not None and n not in only:
            continue
        s = classify(pr)
        if s == "ok" and hold and risky in _labels(pr) and passed not in _labels(pr):
            s = "held"
        print(n, pr.get("headRefOid", ""), "ready" if s == "ok" else s)


def main_verdict(argv):
    arg = lambda k, d: argv[argv.index(k) + 1] if k in argv else d  # noqa: E731
    max_ahead, ahead = int(arg("--max-ahead", 3)), int(arg("--ahead", 0))
    try:
        runs = json.load(sys.stdin)
    except ValueError:
        print("unknown - -")
        return
    if not runs:
        print("unknown - -")
        return
    if any((r.get("status") or "") != "completed" for r in runs[:1]):
        r = runs[0]
        print("pending", (r.get("headSha") or "")[:9], r.get("databaseId", "-"))
        return
    r = runs[0]
    sha, rid = (r.get("headSha") or "")[:9], r.get("databaseId", "-")
    if (r.get("conclusion") or "") == "success":
        print("full" if ahead >= max_ahead else "green", sha, rid)
    else:
        print("red", sha, rid)


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "states":
        states(sys.argv[2:])
    elif cmd == "main":
        main_verdict(sys.argv[2:])
    else:
        sys.stderr.write(__doc__)
        sys.exit(2)
