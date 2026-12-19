#!/usr/bin/env python3
"""encode_lesson.py - logic behind bin/kit-encode-lesson.

  encode_lesson.py write <out-dir> <source-name>   stdin: the model's raw answer; validates, writes <out-dir>/<name>.json
  encode_lesson.py try <candidate.json> <dir>      runs a candidate over a tree; prints one line per match
Review-only: nothing here edits a repo, a hook or CI. A candidate that fails validation is NOT written (exit 3).
"""
import fnmatch
import json
import os
import re
import sys

MODES = ("line-present", "file-present", "file-present-absent")
SEVS = ("critical", "high", "medium", "low")
SKIP = {".git", "node_modules", "dist", "build", ".next", "_worktrees", "__pycache__"}


def validate(c):
    if not isinstance(c, dict):
        return "not a JSON object"
    name = c.get("name")
    if not isinstance(name, str) or not re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", name) or len(name) > 60:
        return "name must be a kebab-case id"
    if c.get("severity") not in SEVS:
        return "severity must be one of %s" % ", ".join(SEVS)
    if c.get("match_mode") not in MODES:
        return "match_mode must be one of %s" % ", ".join(MODES)
    g = c.get("globs")
    if not isinstance(g, list) or not g or not all(isinstance(x, str) and ".." not in x and not x.startswith("/") for x in g):
        return "globs must be a non-empty list of relative patterns"
    for k in ("include_regex", "absent_regex"):
        v = c.get(k)
        if v is None and not (k == "include_regex"):
            continue
        if not isinstance(v, str) or not v or len(v) > 300:
            return "%s must be a non-empty string of at most 300 characters" % k
        try:
            re.compile(v, re.I)
        except re.error as e:
            return "%s does not compile (%s)" % (k, e)
    if c["match_mode"] == "file-present-absent" and not c.get("absent_regex"):
        return "file-present-absent needs absent_regex"
    for k in ("title", "detail", "fix"):
        if not isinstance(c.get(k), str):
            return "%s must be a string" % k
    return None


def write(out, src):
    t = sys.stdin.read()
    i, j = t.find("{"), t.rfind("}")
    try:
        c = json.loads(t[i:j + 1]) if i >= 0 and j > i else None
    except ValueError:
        c = None
    if c is None:
        print("kit encode-lesson: the model did not return a JSON object. Nothing was written. Raw output (first lines):", file=sys.stderr)
        print("\n".join(t.splitlines()[:8]), file=sys.stderr)
        sys.exit(3)
    c["source_lesson"] = src
    why = validate(c)
    if why:
        print("kit encode-lesson: the candidate is invalid (%s). Nothing was written." % why, file=sys.stderr)
        sys.exit(3)
    os.makedirs(out, exist_ok=True)
    dest = os.path.join(out, c["name"] + ".json")
    if os.path.exists(dest):
        print("kit encode-lesson: %s already exists; not overwriting (review it, or delete it first)" % dest, file=sys.stderr)
        sys.exit(3)
    with open(dest, "w", encoding="utf-8") as fh:
        json.dump(c, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    print("kit encode-lesson: wrote candidate %s" % dest)
    print("  It is NOT active. Review it, then try it:  kit encode-lesson --try %s <repo>" % dest)


def try_run(path, root):
    try:
        with open(path, encoding="utf-8") as fh:
            c = json.load(fh)
    except (OSError, ValueError) as e:
        print("kit encode-lesson: cannot read candidate (%s)" % e, file=sys.stderr)
        sys.exit(2)
    why = validate(c)
    if why:
        print("kit encode-lesson: invalid candidate (%s)" % why, file=sys.stderr)
        sys.exit(2)
    inc = re.compile(c["include_regex"], re.I)
    ab = re.compile(c["absent_regex"], re.I) if c.get("absent_regex") else None
    hits, scanned = 0, 0
    for dp, dn, fn in os.walk(root):
        dn[:] = sorted(x for x in dn if x not in SKIP)
        for f in sorted(fn):
            p = os.path.join(dp, f)
            rel = os.path.relpath(p, root).replace(os.sep, "/")
            if not any(fnmatch.fnmatch(rel, g) or fnmatch.fnmatch(os.path.basename(rel), g.split("/")[-1]) for g in c["globs"]):
                continue
            try:
                if os.path.getsize(p) > 1_000_000:
                    continue
                with open(p, encoding="utf-8", errors="replace") as fh:
                    lines = fh.read().split("\n")
            except OSError:
                continue
            scanned += 1
            text = "\n".join(lines)
            mode = c["match_mode"]
            if mode == "line-present":
                for n, ln in enumerate(lines[:20000], 1):
                    if inc.search(ln[:2000]):
                        print("%s:%d  [%s] %s" % (rel, n, c["severity"], c["title"]))
                        hits += 1
            elif mode == "file-present":
                if inc.search(text[:500000]):
                    print("%s  [%s] %s" % (rel, c["severity"], c["title"]))
                    hits += 1
            elif inc.search(text[:500000]) and not ab.search(text[:500000]):
                print("%s  [%s] %s" % (rel, c["severity"], c["title"]))
                hits += 1
    print("kit encode-lesson --try: %d match(es) in %d file(s)" % (hits, scanned))
    sys.exit(1 if hits else 0)


if __name__ == "__main__":
    a = sys.argv[1:]
    if len(a) == 3 and a[0] == "write":
        write(a[1], a[2])
    elif len(a) == 3 and a[0] == "try":
        try_run(a[1], a[2])
    else:
        sys.stderr.write(__doc__)
        sys.exit(2)
