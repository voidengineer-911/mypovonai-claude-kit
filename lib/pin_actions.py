#!/usr/bin/env python3
"""pin_actions.py - logic behind bin/kit-pin-actions. env: FIX=1 rewrites, NESTED=1 also scans nested workflow dirs."""
import fnmatch
import os
import re
import subprocess
import sys

repo = sys.argv[1]
fix = os.environ.get("FIX") == "1"
nested = os.environ.get("NESTED") == "1"

ignore = []
ig_path = os.path.join(repo, ".pin-actions-ignore")
if os.path.isfile(ig_path):
    with open(ig_path, encoding="utf-8") as fh:
        ignore = [ln.strip() for ln in fh if ln.strip() and not ln.startswith("#")]


def ignored(rel):
    rel = rel.replace(os.sep, "/")
    return any(fnmatch.fnmatch(rel, pat) for pat in ignore)


wf_dirs = []
root_wf = os.path.join(repo, ".github", "workflows")
if os.path.isdir(root_wf):
    wf_dirs.append(root_wf)
if nested:
    for dirpath, dirnames, _ in os.walk(repo):
        if ".git" in dirnames:
            dirnames.remove(".git")
        if "node_modules" in dirnames:
            dirnames.remove("node_modules")
        if os.path.basename(dirpath) == "workflows" and os.path.basename(os.path.dirname(dirpath)) == ".github":
            if os.path.abspath(dirpath) != os.path.abspath(root_wf):
                wf_dirs.append(dirpath)
if not wf_dirs:
    # Not a finding (plenty of repos have no CI), but say so: a vanished workflows/ dir must not read as clean.
    print("kit pin-actions: no .github/workflows under %s, nothing to check" % repo, file=sys.stderr)
    sys.exit(0)

USES = re.compile(r'^(?P<pre>\s*-?\s*uses:\s*)(?P<ref>[^\s#]+)(?P<post>\s*(?:#.*)?)$')
SHA = re.compile(r'^[0-9a-f]{40}$')

files = []
for d in sorted(wf_dirs):
    for f in sorted(os.listdir(d)):
        full = os.path.join(d, f)
        if f.endswith((".yml", ".yaml")) and not ignored(os.path.relpath(full, repo)):
            files.append(full)
if not files:
    print("kit pin-actions: workflow dir(s) exist under %s but hold no workflow files" % repo, file=sys.stderr)
    sys.exit(0)

cache = {}


def resolve(owner_repo, ref):
    """owner/repo@ref -> commit sha. Raises on failure; never returns a guess."""
    key = "%s@%s" % (owner_repo, ref)
    if key in cache:
        return cache[key]
    cmd = ["gh", "api", "repos/%s/commits/%s" % (owner_repo, ref), "--jq", ".sha"]
    if os.name == "nt":  # native Windows Python cannot exec a shell-script `gh`; Git Bash can
        cmd = [os.environ.get("KIT_BASH", "bash"), "-c", 'exec gh "$@"', "gh"] + cmd[1:]
    try:
        out = subprocess.run(cmd, capture_output=True, text=True)
    except OSError as e:
        raise RuntimeError("%s: gh is not available (%s)" % (key, e))
    sha = out.stdout.strip()
    if out.returncode != 0 or not SHA.match(sha):
        why = (out.stderr or "no sha returned").strip().splitlines()
        raise RuntimeError("%s: %s" % (key, (why[0] if why else "no sha returned")[:120]))
    cache[key] = sha
    return sha


mutable, unresolved, rewritten = [], [], 0
for path in files:
    with open(path, encoding="utf-8", newline="") as fh:
        text = fh.read()
    eol = "\r\n" if "\r\n" in text else "\n"
    lines = text.split(eol)
    changed = False
    for i, line in enumerate(lines):
        m = USES.match(line)
        if not m:
            continue
        spec = m.group("ref").strip('"\'')
        if spec.startswith("./") or spec.startswith("docker://") or "@" not in spec:
            continue
        target, _, ref = spec.rpartition("@")
        if SHA.match(ref):
            continue
        rel = os.path.relpath(path, repo)
        if not fix:
            mutable.append((rel, i + 1, spec))
            continue
        parts = target.split("/")
        if len(parts) < 2:
            unresolved.append((spec, "not an owner/repo reference"))
            continue
        try:
            sha = resolve("/".join(parts[:2]), ref)
        except RuntimeError as e:
            unresolved.append((spec, str(e)))
            continue
        lines[i] = "%s%s@%s # %s" % (m.group("pre"), target, sha, ref)
        changed = True
        rewritten += 1
    if changed:
        # same-directory temp + rename: a half-written workflow file is a broken repo
        tmp = os.path.join(os.path.dirname(path), ".%s.pin.tmp" % os.path.basename(path))
        with open(tmp, "w", encoding="utf-8", newline="") as fh:
            fh.write(eol.join(lines))
        os.replace(tmp, path)

if not fix:
    if mutable:
        print("kit pin-actions: %d mutable action reference(s), every `uses:` must be a commit SHA:" % len(mutable))
        for f, ln, ref in mutable:
            print("  %s:%d: %s" % (f, ln, ref))
        print("  fix: kit pin-actions --fix --repo <repo>")
        sys.exit(1)
    print("kit pin-actions: all action references pinned across %d workflow file(s)" % len(files))
    sys.exit(0)

if unresolved:
    print("kit pin-actions: %d reference(s) could NOT be resolved, nothing was assumed:" % len(unresolved))
    for ref, why in unresolved:
        print("  %s  (%s)" % (ref, why))
    sys.exit(2)
print("kit pin-actions: pinned %d reference(s) across %d workflow file(s)" % (rewritten, len(files)))
